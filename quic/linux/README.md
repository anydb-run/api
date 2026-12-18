# Linux 单端口 QUIC 多进程

`serve_workers(..., workers=2, h3_port_base=15443)` 在 Linux 上让每个 worker 独占一个非阻塞 UDP socket，共用 15443。macOS 和 Windows 分别使用 15443、15444。单 worker 仍可直接绑定，无需路由进程。

## 启动

编译需要 Linux UAPI 头文件、带 BPF 后端的 Clang、llvm-objcopy、C 编译器和 GNU Make。默认构建小端 BPF，适合 x86-64 和小端 ARM64。

```sh
make -C quic/linux
sudo quic/linux/hio-quic-router 127.0.0.1 15443 "$(id -u)"
```

第三个参数是业务 worker 的有效 UID。示例仅在回环地址监听。生产环境由服务管理器独立启动路由进程，用受保护的可执行文件，授予加载网络 BPF 程序和操作映射表所需的权限。业务程序不需要这些权限。路由进程和 worker 需要同一网络命名空间、相同的监听地址、协议族和端口。一个地址和端口只运行一个路由进程。

在另一个终端按普通用户启动示例。启动屏障最长等待 15 秒。缺少路由进程或某个 worker 未能加入时启动失败，不会退回普通的四元组散列。

```sh
moon run hio/http/native/interop --target native --release -- --workers
curl --http3-only --cacert _build/hio-interop_cert.pem -o /dev/null -w '%{http_version} %{http_code} %{size_download}\n' https://127.0.0.1:15443/stream
```

## 滚动升级

1. 保持路由进程运行。在同一地址和端口启动第二代业务进程。每代支持 2 到 256 个 fork worker，两代的 worker 数可以不同。两个版本的测试证书、日志和就绪文件应各用独立目录。
2. 新 worker 通过本机 Unix socket 接收各自的 UDP fd。路由进程收到全部就绪确认后，一次更新活动代和 worker 数量。观察日志中的 `active` 及应用就绪状态，验证新连接的证书或版本。
3. 老 worker 继续处理已发出的 Retry 和现有连接。让服务管理器在排空窗口结束后向旧 worker 发送 TERM。建议覆盖 Retry 有效期和业务长请求，按应用需要确定最终退出时限。等旧代的全部 `leave` 后再发布下一代。
4. TCP 监听生命周期由应用单独管理。两代并行绑定同一个 TCP 端口时要启用 TCP 的 `reuse_port`，或者由外部入口管理 TCP。UDP 路由进程不接管 TCP，不自动停止旧 worker，也不迁移已有连接的密钥或内存状态。

## 数据路径

- 内核 [SK_REUSEPORT](https://docs.ebpf.io/linux/program-type/BPF_PROG_TYPE_SK_REUSEPORT/) 程序将无令牌的 QUIC v1 Initial 送至活动代。可直接读取的头部走快速路径，非线性 skb 使用 `bpf_skb_load_bytes`。
- 共享端口的服务端 CID 使用 2 字节大端槽号和 8 字节随机数。地址验证令牌覆盖完整 CID。槽号只提供路由提示，认证仍由 QUIC 完成。独立端口保留 8 字节 CID。
- 带令牌的 Initial、Handshake 和短包使用 [REUSEPORT_SOCKARRAY](https://docs.ebpf.io/linux/map-type/BPF_MAP_TYPE_REUSEPORT_SOCKARRAY/) 的稳定槽号。目的槽位不存在时丢弃。源端口变化后的连接能否继续使用，还取决于用户态的路径验证。
- 路由进程持有一个维持组生命周期的 socket，正常数据直接到达 worker。没有固定到 bpffs 的对象。请勿在业务滚动升级期间重启路由进程。worker 异常退出时，其已有连接会丢失。活动代仍有存活 worker 时，新连接暂时集中到一个存活 worker。

## 内核路由回归测试

单独使用一个测试端口。先运行路由进程，在另一终端执行测试，结束后停止测试路由进程。

```sh
make -C quic/linux all route-test
sudo quic/linux/hio-quic-router 127.0.0.1 35443 "$(id -u)"
```

```sh
quic/linux/route-test 35443
```

测试用两个独立的 socket 模拟两代，覆盖新 Initial、Retry 返回包、Handshake、短包、客户端更换源端口和旧槽位退出。真实 HTTP/3 握手还需上面的互操作示例。
