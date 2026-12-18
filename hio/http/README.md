# HTTP 服务端

业务层实现 `srv.Service`，通过 `srv.RespSink` 写响应。新增协议时复用这两个接口。`i18n` 软链接只指向文档。

| 包 | 职责 |
| --- | --- |
| `base`、`srv`、`mw` | 通用类型、路由、请求与响应、中间件 |
| `cf` | Cloudflare Wasm GC 入口，TLS 和 HTTP 传输由平台处理 |
| `native` | worker、TCP/UDP 监听、协议选择、压缩、退出 |
| `h1` | HTTP/1.1 解析、连接复用和响应编码 |
| `h2` | HTTP/2 帧、流、连接和流级收发窗口 |
| `h3` | HTTP/3 控制流、请求流、帧和 QUIC 事件驱动 |
| `internal/mux` | HPACK/QPACK、Huffman、伪首部校验、请求体预算和响应分发 |
| `compress` | 三种 native 协议共用的协商、编解码池和流式收尾，调用仓库里的 `zstd` |

## Native 入口

Linux、macOS 和 Windows 的 PEM 入口共用自研 `tls13`。`ServerConfig.tls` 需要证书链和匹配的 P-256 私钥。TLS 1.3 通过 ALPN 选择 H2 或 H1，明文只接 H1。支持 AES-128-GCM / SHA-256，密钥交换优先 X25519MLKEM768，兼容 X25519。`ServerContext` 归 worker 所有。Windows 的服务端也使用 PEM。客户端的系统证书链及自定义信任库见 [x509](../../x509/USAGE.md)。自研密码和协议代码仍处于实验阶段，尚未完成独立安全审计。

`quic` 通过 `tls13` 复用握手、证书与密钥派生，独立完成 UDP 包保护、流和重传。`h3` 负责 HTTP/3 帧及 QPACK。升级时可分别替换 UDP 和 TCP 入口。QUIC 与 TCP 共享 worker 的证书，换证无需重启监听器。参见 [独立模块用法](../../quic/USAGE.md)。

- 单 worker 在 `@sys.run` 中调用 `server.serve_h3(host, port)`，TCP 和 UDP 用同一端口号。端口传 0 时先分配 TCP 端口。UDP 绑定失败会导致启动失败。
- 多 worker 调用 `@native.serve_workers(host, port, app, workers=2, h3_port_base=15443, cfg~)`。每个 worker 进程独占一个事件循环。Linux 先启动[单端口 QUIC 路由进程](../../quic/linux/README.md)，两个 worker 都使用 UDP 15443。macOS 和 Windows 分别使用 15443、15444。TCP 响应通过 `Alt-Svc` 发布对应端口。
- Linux 滚动升级时保留路由进程。新一代全部注册后接手新连接，已有连接按服务端 CID 送回旧 worker。由服务管理器安排旧代退出。外部负载均衡器仍需把同一连接送至同一台主机。H3 暂不支持 `ctrl_uds` 交接。

## 证书来源与热更新

### 按域名加载

`@tls.ServerTls::new(loader)` 启用动态 SNI。启动不查询证书库。收到完整 ClientHello 后，从 [TLS server_name](https://www.rfc-editor.org/rfc/rfc6066.html#section-3) 提取小写 ASCII 域名，传给异步 `@tls.CertLoader.load(self, host, current)`。国际化域名使用 A-label 形式。缺少 SNI、域名格式错误或首次加载失败时终止这次握手。TCP 和 QUIC 只暂停等待选证的连接。

下面使用仓库的 [PostgreSQL 加载器](../../pg/cert/README.md)。每个 worker 使用自己的连接池。库中按规范化后的 `host` 建唯一索引，前两列提供叶证书在前的 PEM 证书链和 P-256 私钥，在同一事务内更新。

```moonbit
let pool = @pg.Pool(@pg.PoolConfig(db, max_size=8))
defer pool.close()
let loader = @cert.Loader::pooled(
  pool,
  "SELECT chain, private_key FROM tls_cert WHERE host = $1",
)
let tls = @tls.ServerTls::new(loader, cache={
  ..@tls.CertCache::default(),
  capacity: 4096,
  max_loading: 32,
})
let cfg : @native.ServerConfig = {
  ..@native.ServerConfig::default(),
  tls: Some(tls),
}
```

`@cert.Loader::new(db, sql)` 每次加载单独建立连接。两种加载器在动态模式下都把域名绑定到 SQL 参数 `$1`，其余参数依次后移。自定义加载器可以返回 `Some(@tls.CertBundle::pem(chain, key))` 或 `Some(@tls.CertBundle::files(cert_path, key_path))`。参数 `current` 是当前证书链的有效期，首次查询为 `None`。加载器返回 `None` 在首次查询时表示未知域名，在刷新时表示未变更。删除数据库行不会立即撤销已缓存的证书。

也可以使用 `@tls.ServerTls::directory("/srv/certs")`。例如 `a.example.test` 对应 `/srv/certs/dns-a.example.test/fullchain.pem` 和同目录的 `key.pem`。目录读取是同步的，适合本地文件。只引用一种加载方式时，release 构建可裁掉另一种加载入口。同一个程序通过运行时选项切换两种来源时会保留两条路径。

### 每个 worker 的缓存

- H1、H2、H3 共用 [LRU](../../lru/lru.mbt)。以完整域名为键，默认最多 4096 项。命中不访问证书来源。新证书须在有效期内、与私钥匹配且叶证书 SAN 覆盖该域名。通配符只匹配一级子域名，加载器仍然收到完整域名。
- [singleflight](../../singleflight/singleflight.mbt) 合并相同域名的并发查询。默认最多同时加载 32 个域名，达到上限时拒绝新的冷查询。未知域名缓存 30 秒，临时错误缓存 3 秒，二者共用独立的 1024 项 LRU。
- 一个后台任务按[最近刷新时间](../../heap/indexed_heap.mbt)唤醒。淘汰时同步删除对应的定时项。每个 worker 独立刷新，切换时间可能不同。已有连接继续使用原会话密钥。
- 数据库默认每小时检查，文件默认每分钟检查。为错开同批证书的加载时间，常规检查和重试间隔达到 10 秒时可随机提前最多 10%，续期边界按缓存项固定提前。相同 PEM 内容通过 32 字节摘要识别，仍查询证书来源，跳过重复解析和密钥匹配。距整条链最早到期时间 24 小时开始提高检查频率。此阶段或刷新失败后最多等待 5 分钟，临近过期进一步缩短。加载器超时默认 30 秒，连接本身也受握手超时限制。使用 `refresh={ ..@tls.CertRefresh::default(), check_interval_s: 600, }` 调整。证书来源负责续签。刷新失败时保留有效证书，已过期的证书不能用于新握手。
- 域名库的总量与驻留容量分别配置。按每个 worker 的活跃域名数、证书链大小和内存预算调整容量。对于允许多域名的证书，业务层仍应逐请求根据 Host 或 `:authority` 路由和授权。参见 [H2 连接复用](https://www.rfc-editor.org/rfc/rfc9113.html#section-9.1.1) 和 [H3 连接复用](https://www.rfc-editor.org/rfc/rfc9114.html#section-3.3)。

### 单一证书

`@tls.ServerTls::files("fullchain.pem", "key.pem")` 或 `@tls.ServerTls::single(loader)` 适用于单一证书，也允许客户端不发送 SNI。此模式在 worker 就绪前完成首次加载，调用加载器时域名为空字符串。数据库查询只使用调用方提供的固定参数。

### 其他框架接入

旧的 `@trait.ServerTlsConfig` 和逐连接传入凭据的 `@tls.accept_tls` 已移除。每个事件循环在开始接收连接前调用一次 `let store = @tls.CertStore::open(tls)`。在监听器所属的任务组中启动 `tg.spawn_bg(() => store.watch(), no_wait=true)`。关闭监听器时退出该任务组。

- TCP 使用 `store.accept(raw, offer_h2=true)`。只需要传输接口时，`store` 也实现了 `@trait.TlsAcceptor`，调用 `accept_tls(raw)`。
- QUIC 使用 `@quic.bind_with_context(host, port, store.context(), alpn="h3")`。动态模式下收到 `conn.take_sni()` 返回的名称后调用 `store.resolve(name)`，再将结果传给 `conn.resume_handshake(ctx)`。
- `@native.Server` 已完成上述步骤，应用只需提供启动配置。

## 协议边界

H2/H3 读取 `cfg.h1` 的请求限制。默认首部预算为 16 KiB、100 个字段，最多 64 个并发请求流。服务在收到完整首部后即可通过 `read_chunk()` 消费请求体。默认单请求体上限和每连接 `read_all` 的共享额度均为 16 MiB。应用持有的流式分块、协议缓冲区及解压输出需要另计内存。

H2/H3 的 `ServerConfig.write_timeout_ms` 默认 30000，设为 0 可关闭。请求流等待发送额度时开始计时，实际写入取得进展后重新计时。同连接其他流的通知不会延长等待。超时取消阻塞的请求流。持续有写入进展的长响应没有总时长限制。此设置不覆盖 H2 底层 TCP 套接字整体写入阻塞。

H2 的连接接收窗口按半窗批量回补，每条流在应用取走数据后回补自己的窗口。H3 可以分多次读出一个 DATA 帧。三个协议的 `read_chunk()` 都不保证保留业务帧边界。二进制消息请用长度前缀等方式独立分帧。需要确认请求体长度的操作，应在读到 EOF 后提交。

请求解压默认先读取完整压缩体。设置 `CompressConfig.stream_req_decompress=true` 后，单层 zstd 会在应用读取时解压，多层仍按总大小、窗口和层数限制走缓冲路径。按需解压时不提供解压后的 Content-Length。需要验证完整帧和校验和的业务，应在读取到 EOF 后再提交结果。

每个 QUIC 监听器强制 Retry。地址令牌绑定 IP、端口和连接 ID，有效期约 10 秒。未完成握手或等待接收的连接合计最多 128 个。`max_connections` 可降低每个监听器 1024 的硬上限。应用层也会检查共享的 TCP/UDP 活跃连接数。H3 每条连接支持最多 64 条并发双向流和 8 条对端单向流。QUIC 连接接收窗口从 1 MiB 开始，双向流从 256 KiB 开始，随消费速度、RTT 和内存压力调整，最大 16 MiB，已完成的请求释放双向流额度。见 [连接迁移、丢包与换钥](../../quic/USAGE.md)。未开启 0-RTT，QPACK 动态表容量为零，H2 的 HPACK 动态表限 4096 字节。H2/H3 暂不支持 CONNECT、请求尾部字段和完整的 GOAWAY 排空流程。

默认启用 zstd。根据 [Accept-Encoding](https://www.rfc-editor.org/rfc/rfc9110.html#section-12.5.3) 和响应元数据决定是否压缩，通常跳过小于 512 字节的已知长度响应。若客户端拒绝 identity，允许压缩的小响应也可使用 zstd。应用已设置 Content-Encoding 时保持原样，由应用负责对应编码的协商。

## 早期数据与重放

TLS 1.3 不协商 `early_data`。QUIC v1 在查找 CID 和处理帧之前，按 Length 跳过 0-RTT 包，不确认、不缓存、不交给业务。一个 UDP 数据报里后续的握手包仍能正常处理。Retry 验证地址，不能提供业务请求去重。参见 [RFC 9001 第 4.6.2 节](https://www.rfc-editor.org/rfc/rfc9001.html#section-4.6.2) 和 [RFC 8446 第 8 节](https://www.rfc-editor.org/rfc/rfc8446.html#section-8)。

反向代理或 CDN 可能在前一跳接收早期数据。H1、H2、H3 和 Cloudflare Wasm GC 入口收到任何 `Early-Data` 请求字段时，默认对所有方法返回 [425 Too Early](https://www.rfc-editor.org/rfc/rfc8470.html#section-5.2)，包括 GET、重复字段和非标准值。不会进入路由和请求解压。H1 不发送 100 Continue，已在传输的请求体最多排空 250 毫秒再关闭连接。H2/H3 在头部结束时回包，其他流仍可继续。

部署时应在前置 TLS 终止点禁用早期数据，或确保它按 [RFC 8470](https://www.rfc-editor.org/rfc/rfc8470.html#section-5.1) 向源站转发标记。若代理丢弃标记，源站无法辨认前一跳是否使用早期数据。普通请求重试仍需业务层保证幂等。

### 同端口多域名回环测试

运行 `moon run --target native hio/http/native/interop -- --sni`。在另一个终端测试两个域名。将 `--http2` 换成 `--http3-only` 可测 QUIC。

```sh
port=$(cat _build/hio-interop.port)
for n in a b; do
  curl --noproxy '*' --http2 --resolve "$n.example.test:$port:127.0.0.1" \
    --cacert "_build/sni-$n.pem" -o /dev/null -w '%{http_version} %{response_code}\n' \
    "https://$n.example.test:$port/"
done
```

## Windows x64 编译

安装 MoonBit 和带 C++ x64 工具、Windows SDK 的 Visual Studio Build Tools。在 x64 Native Tools Command Prompt 进入仓库根目录，确认 `where cl` 指向对应的 MSVC 工具目录。以下环境变量只影响当前命令行。

```bat
set "CC=cl.exe"
set "CL=/utf-8 /D_CRT_SECURE_NO_WARNINGS"
moon test --target native --release crypto/native x509 tls13 quic hio/tls hio/http/h3 zstd hio/http/compress
moon build --target native --release hio/http/native/interop
```

不需要安装 OpenSSL。保留 x64 基线指令集，zstd 按 CPU 和操作系统支持选择向量路径。不要为整个程序强制指定 `/arch:AVX512`。

## 本机互操作验证

在仓库根目录运行。测试服务只监听回环地址，自签证书和 TCP 端口文件位于 `_build`。可以在启动命令后追加 `-- --tcp-only` 或 `-- --workers`。另开终端执行客户端命令，H3 需要支持 HTTP/3 的 curl。

```sh
moon run hio/http/native/interop --target native --release
```

```sh
port=$(cat _build/hio-interop.port)
cert=_build/hio-interop_cert.pem
curl --http1.1 --cacert "$cert" -D - -o /dev/null "https://127.0.0.1:$port/"
curl --http2 --cacert "$cert" -H 'Accept-Encoding: zstd' -sS "https://127.0.0.1:$port/" | zstd -dc | wc -c
curl --http3-only --cacert "$cert" -H 'Accept-Encoding: zstd' -sS "https://127.0.0.1:$port/stream" | zstd -dc | wc -c
moon run zstd/bench --target native --release
```

向 `/duplex` POST 二进制数据可测试边读边回传。追加启动参数 `-- --stream-zstd` 可测试流式请求解压。向 `/echo` POST 时，服务会读完请求再返回，最多读取 1 MiB。

单 worker 的两个解压结果应分别为 8192 和 196608 字节。多 worker 测试在 Linux 使用 15443，在其他平台分别测试 15443 和 15444。基准的 `stream` 项先逐块校验解压结果，再测量约 1 MiB JSON 每 512 字节刷新一次时的压缩吞吐。

## 请求头处理基准

运行 `moon bench --target native --release --no-parallelize hio/http/compress hio/http/internal/mux`。下表是 macOS ARM64 每组 10 次、每次 10 万轮的平均耗时，单位为 ns。压缩协商使用已构建的请求头，H2/H3 从已解码的字段构造请求。测量不包含 HPACK/QPACK 解码、实际压缩、TLS 或网络传输。

| 操作 | 优化前 | 优化后 |
| --- | ---: | ---: |
| 无 Accept-Encoding | 37 | 32 |
| 浏览器常见编码列表 | 222 | 106 |
| 含 q 权重的编码列表 | 387 | 150 |
| 二进制响应压缩策略及 Vary | 320 | 165 |
| H2/H3 请求构造 | 677 | 365 |

H1 使用 `interop --plain` 预热 200 次，再连续请求 10000 次。移除请求体和响应写入器之间的循环引用后，服务进程 RSS 增量从 2480 KiB 降至 0 KiB。两轮 curl 总耗时分别为 0.715 秒和 0.740 秒。此项用于观察内存留存，单轮时间不足以推断吞吐变化。

## zstd 编码器测量和待验证项

下表使用同一份 JSON 语料、level 3、release 构建，数字是首轮配对测量的压缩吞吐，单位为 MB/s。两种机器上 15 个整块测试项和流式测试项的输出长度均与改动前一致。流式输出为 128053 字节。x86 另两轮流式复测为 329 → 488 和 326 → 563 MB/s。数据仅反映编码器，未计入 TLS、传输或业务开销。

| 测试机器 | 每 512 字节刷新 | 整块压缩 |
| --- | ---: | ---: |
| macOS ARM64 NEON | 350 → 712 | 1454 → 1431 |
| Linux x86-64 AVX-512 / BMI2 | 327 → 559 | 1037 → 1101 |

主要收益来自减少每次刷新时的历史窗口搬移。保留 ARM NEON 路径，x86 短匹配优先使用 SSE2，较长匹配再用宽向量。ARM 整块测试有小幅回退，部署前应使用实际响应分布重复测试。

macOS ARM64、Linux x86-64 和 Windows x64 真机完成了 H1/H2/H3 回环测试。Windows 使用 MSVC x64 编译，另外验证了 chunked 二进制回显和 H3 的 zstd 协商。H3 按连接唤醒任务，连接内各流仍共享唤醒条件。路径 MTU 探测、按字节控制的拥塞窗口和超时重传仍需真实移动网络及多连接长时间测试。

## 二进制帧与分块传输

`sink.write_chunk(view)` 将当前分块交给协议层，适合实时流。QUIC 在发送额度允许时立即发送首段，连续的小写入可合包，剩余数据通过下一轮调度发出。`@srv.write_frames(sink, frames[:])` 适合已经在内存里的多条消息。每次调用把相邻的小帧合成最多 16375 字节的写入，大帧直接交给 sink，调用返回前发送最后一批。每次写入均检查背压或断连，批量方法返回 false 后应停止生产。启用 zstd 时每批只需刷新一次。应用需要自己保留帧长度或定界符，接收端按应用协议解析连续字节流。

```moonbit
sink.send_head(200, headers)
if !@srv.write_frames(sink, frames[:]) {
  return
}
sink.finish()
```

[HTTP/1.1 chunked](https://www.rfc-editor.org/rfc/rfc9112.html#section-7.1) 使用十六进制块长度。流式响应省略 Content-Length 时由 H1 选择分块编码，显式指定 chunked 也经过同一个编码器。空写不结束响应，finish 只写一次终止块。H2/H3 使用自己的 DATA 帧，不要在业务代码里添加 HTTP 分块前后缀。

H1 在写完响应头后收缩超过 256 字节的首部缓冲。块头、载荷和尾部分开传给传输层。Linux 和 macOS 上的明文 TCP 以及 Linux 的 kTLS TX 尝试一次非阻塞 sendmsg，遇到背压只等待套接字可写，从原始切片的未发送位置继续。Windows 的 IOCP 异步发送每次最多复制 16 KiB。软件 TLS 将三段数据直接封装为记录，单批最多处理 64 KiB 明文，密文随本次写入释放。

长连接应串行等待 `write_chunk` 返回后再复用输入缓冲。等待期间切片会保留整个底层对象，避免从大对象中切出小帧后长期排队。启用 zstd 的流还会保留压缩窗口和匹配表，其大小取决于数据内容和 `stream_window_log`。

H2 写缓冲区归连接所有，H3 写缓冲区归请求流所有，两者按需增长。单个 H1 发送者连续写入约 256 KiB 或 64 个小块后让出事件循环。

## Linux kTLS 验证

`CONFIG_TLS=m` 时可用 `sudo modprobe tls` 加载模块。测试机已用 `/etc/modules-load.d/hio-ktls.conf` 配置开机加载。启动 `interop --tcp-only`，在请求前后读取 `/proc/net/tls_stat`。对照组可使用 `--tcp-only --software`，明文可使用 `--plain`。

- `TlsTxSw` 和 `TlsRxSw` 表示内核软件处理的发送与接收会话数，`TlsTxDevice` 和 `TlsRxDevice` 对应网卡处理。计数覆盖整个网络命名空间。首次开启后在回环地址分别发起一次 H1 和 H2 请求，两项软件计数从 0 增至 2，设备计数和解密错误为 0。当前物理网卡驱动没有报告硬件 TLS 卸载能力。
- [Linux kTLS](https://docs.kernel.org/networking/tls.html) 在握手完成后接管 TCP 的 TLS 记录加解密。`TlsClient::ktls_status()` 只在双向安装成功时返回 `Offloaded`，单向成功时另一方向仍使用用户态实现。TCP TLS 支持 KeyUpdate，已卸载方向需要内核支持重新安装密钥。QUIC 使用 UDP，独立进行包保护。

### 查看单条连接使用的实际路径

客户端或服务端握手完成后，可按需调用 `TlsClient::record_paths()`，独立使用时调用 `tls13.Session::record_paths()`。返回值中的 `tx` 和 `rx` 分别表示发送和接收。会话尚未就绪或已关闭时返回 `None`。

| 返回值 | 含义 |
| --- | --- |
| `UserSpace` | 自研 TLS 记录层在用户态处理 |
| `KernelSoftware` | kTLS 使用内核软件路径 |
| `Device` | 内核报告当前方向使用网卡 TLS 卸载 |
| `KernelUnknown` | kTLS 已安装，系统未提供该方向的诊断结果 |

H1/H2 使用同一套 `SOL_TLS` 密钥安装路径，由内核决定是否交给网卡。诊断按需查询当前 TCP 连接，按 socket cookie 匹配结果，不读取密钥。避免逐包或逐请求查询。网卡配置可能发生变化，`Device` 表示会话配置，不能证明每个包都在硬件处理。见 [Linux kTLS 网卡卸载](https://docs.kernel.org/networking/tls-offload.html)。

核对内核、网卡驱动和 TLS 版本。当前查阅的 [Linux 主线设备收发代码](https://github.com/torvalds/linux/blob/master/net/tls/tls_device.c) 仅允许 TLS 1.2。服务端保持 TLS 1.3，内核不支持相应版本的硬件处理时使用软件路径。QUIC 基于 UDP，不经过 TCP kTLS。

### 原生协议回环测量

Linux x86-64，release 构建。用同一台机器交替运行本轮改动前后的二进制，各启动 4 次。每次每个负载使用 curl 复用一条连接请求 6 次，舍弃首轮，取 20 次样本的 time_total 中位数。单位为毫秒，左侧为改动前，右侧为改动后。H1 和 H2 开启 kTLS，三种协议都不请求压缩。

| 负载 | H1 | H2 | H3 |
| --- | ---: | ---: | ---: |
| 8192 × 128 字节，逐帧提交 | 51.90 → 41.11 | 56.24 → 45.16 | 42.45 → 10.38 |
| 相同数据，整批提交 | 0.81 → 0.70 | 0.93 → 0.76 | 5.57 → 5.54 |
| 256 × 64 KiB | 11.27 → 9.92 | 13.05 → 11.14 | 92.56 → 85.96 |

小帧逐次写入提升最明显。整批提交时 H3 变化很小，短轮次测试的结果有波动。回环耗时不代表公网时延或并发吞吐。

### 早期 H1 回环测量

使用 release 构建和 curl HTTP/1.1，在一条连接中连续下载同一路径 6 次，舍弃首轮，取另 5 次的 time_total 中位数。未请求 zstd。以下是更换 TLS 后端之前的 x86 Linux 两轮测量，单位为毫秒。基线也已开启内核 TLS。小帧两种方式均发送 8192 × 128 字节，大帧发送 256 × 65536 字节。

| 负载 | 改前 | 改后 | 显式批量 |
| --- | ---: | ---: | ---: |
| HTTPS 小帧 | 42.02 / 49.87 | 43.28 / 44.07 | 1.01 / 0.75 |
| HTTPS 大帧 | 13.04 / 15.03 | 11.10 / 10.93 | — |
| 明文小帧 | 46.00 / 42.47 | 39.17 / 34.71 | 0.42 / 0.41 |
| 明文大帧 | 4.00 / 4.17 | 4.47 / 3.10 | — |

`/small` 每帧刷新，`/batched` 一次提交整批，`/binary` 逐个发送大帧。批量测试衡量已就绪消息的总耗时，不能推算实时消息的首帧延迟。明文大帧变化方向不稳定。回环测试没有覆盖公网丢包或真实网卡吞吐。

```sh
curl --http1.1 --cacert "$cert" -fsS -o /dev/null -w '%{http_code} %{size_download} %{time_total}\n' "https://127.0.0.1:$port/small?i=[1-6]"
```
