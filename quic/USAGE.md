# 独立使用原生传输模块

按需要导入包，每个模块仅面向 native。Cloudflare Wasm GC 入口由平台负责连接与加密。

| 模块 | 对外接口 | 使用场景 |
| --- | --- | --- |
| `anydb/api/crypto/native` | `acceleration`、`seal`、`unseal`、`x25519` | AES-128-GCM 与 X25519。调用方保证同一密钥下不重复使用 nonce |
| `anydb/api/x509` | `TrustStore::system`、`from_pem_file`、`from_pem`、`verify` | [系统信任策略或独立根证书集合](../x509/USAGE.md) |
| `anydb/api/tls13` | `ServerContext`、`Session` | 事件循环无关的 TLS 记录收发及可选 kTLS |
| `anydb/api/quic` | `bind`、`bind_with_context`、`Handle` | QUIC v1 服务端。自选 ALPN，独立管理 UDP 和流 |

## 驱动 QUIC

每个事件循环独占一个监听器。在自己的框架中可独立导入 `quic`，无需引入 hio、路由或 HTTP 编解码器。

```moonbit
let ep = @quic.bind("127.0.0.1", 0, cert, key, alpn="rpc-v1", max_connections=256).unwrap()
defer ep.close()
let port = ep.local_port()
```

1. 调用 `ep.tick()` 处理一批数据报与超时。返回负数表示监听器关闭。在 POSIX 上等待 `ep.fd()` 可读或返回的毫秒数到期。Windows 使用非阻塞轮询，`fd()` 返回 -2，可将轮询间隔限制在 1 至 5 毫秒。
2. 调用 `ep.accept()` 直到返回 `None`。连接的 `handshake()` 返回 0 表示等待下一次监听器事件，1 表示已验证 Finished，-1 表示关闭。
3. 新连接先检查一次握手和可读状态。此后每次 `tick()` 完成后循环读取 `ep.next_ready()`，返回 0 表示已取完。用 `conn.connection_id()` 在当前 worker 内查找连接，处理可读流、发送额度和关闭事件。同一连接的多个通知会合并。对端单向流只能读，双向流可以读写。每个连接可用 `conn.open_uni()` 创建一条本端单向流。
4. 在握手完成后调用 `conn.accept_stream()` 取出可读流。`stream.read(buf)` 返回正数表示字节数，0 表示等待，-2 表示 FIN，-1 表示错误。`stream.write(view)` 可能短写，返回 0 时等待下一次事件再试。空视图发送 FIN，成功时返回 1。最后调用 `close()` 释放应用引用，已排队的流数据仍由连接持有直到确认或连接关闭。
5. 关闭连接会停止该连接的发送。需要优雅结束时先等应用层确认。不要跨线程共享句柄。

### 动态 SNI

使用 `@tls13.ServerContext::sni()` 创建动态上下文，再调用 `bind_with_context`。连接握手返回 0 时检查 `conn.take_sni()`。若取到名称，在该连接自己的任务中异步加载并验证证书，调用 `conn.resume_handshake(ctx)` 并检查结果。加载失败则关闭连接。等待期间继续驱动其他连接和监听器。每个名称仅交付一次，超时后的恢复会失败。

TCP 对应的状态是 `NeedCertificate(name)`。调用 `session.select_certificate(ctx)` 成功后继续驱动 `handshake()`。直接使用底层接口时，调用方负责检查域名匹配。使用 `@tls.CertStore::resolve` 时已包含域名校验和缓存。

### 事件循环与批量收发

每个监听器维护就绪队列和按截止时间排序的最小堆。每轮最多接收 64 个数据报，并处理最多 64 个已到期的连接定时器。应用写入也可能改变下一次发送时间。应用任务运行后应及时再次调用 `tick()`，以便发送剩余小帧和更新等待时间。

Linux 使用 `recvmmsg` 和 `sendmmsg`，每批最多 16 项。套接字支持时启用 UDP GRO 和 GSO。接收时逐段解析，发送只提交内核已接收的前缀。macOS 和 Windows 沿用单数据报收发。各平台都可以在连续小写入时合并同一流的相邻数据。

## 驱动 TLS

每个事件循环创建一个 `context = @tls13.ServerContext::new()`，调用 `context.load_files(cert, key)` 或 `context.load_pem(chain, key_bytes)` 并检查返回值。TCP 新连接调用 `context.accept_loaded(offer_h2=true)`，QUIC 通过 `@quic.bind_with_context(host, port, context, alpn="rpc-v1")` 共用同一实例。在同一事件循环上再次加载，成功后新的握手自动使用新证书。需要定时刷新时，见 [HTTP 证书配置](../hio/http/README.md#证书来源与热更新)。

反复调用 `session.handshake()`。遇到 `NeedInput` 时将收到的数据交给 `feed`，遇到 `NeedOutput` 时用 `take_output` 取出并完整写出。遇到 `Failed` 时关闭。连接建立后可以检查 `is_h2()` 和 `is_hybrid()`。

`read_into` 需要至少 16384 字节的缓冲区。用户态发送时根据 `write` 的返回值推进视图，及时排空输出。Linux 在最后一次握手输出写完后可以调用 `offload(fd)`。位 0 表示直接向 socket 写明文，位 1 表示 `read_into` 直接从内核收取记录。切换前可用 `recv_handshake` 避免多读首条业务记录。应用始终负责关闭 fd。

`read_into` 返回 -2 时需要串行处理对端的 KeyUpdate 请求。获取写锁后再检查 `needs_update()`，调用 `update_keys()` 应答。返回 0 时等待可写后重试，1 时用户态发送方排空输出，-1 时关闭连接。主动要求对端换钥可传 `request_peer=true`。启用 kTLS 后内核必须支持重新安装对应方向的密钥。直接向 fd 写入的框架需自行统计发送量并定期换钥，`hio/tls` 已处理这一逻辑。

## 拒绝 0-RTT

服务端不协商 TLS 早期数据。QUIC 在包边界跳过 0-RTT，保留同一数据报内其他有效包。连接句柄可能在握手完成前可见，只有验证 Finished 后才能接收请求流。自定义协议若位于代理之后，需要处理代理转发的早期数据标记。HTTP 入口的策略见 [早期数据与重放](../hio/http/README.md#早期数据与重放)。

## 自动路径 MTU 探测

`conn.path_mtu()` 和 `stream.path_mtu()` 返回已确认的 UDP 负载上限，包含 QUIC 头和认证标签，不包含 UDP 或 IP 头。监听器或已关闭的句柄返回 -1。

实现采用 [RFC 9000 第 14 节](https://www.rfc-editor.org/rfc/rfc9000.html#section-14) 和 [RFC 8899](https://www.rfc-editor.org/rfc/rfc8899.html) 的数据报探测思路。握手先用 1200 字节上限。应用累计提交至少 1200 字节、仍有待发送数据且拥塞窗口有空间时，单独发送包含 PING 和 PADDING 的探测包。只有对应包号被确认才提高业务数据上限。常用探测档位为 1350、1452 和 1472。IPv6 上限为 1452，IPv4 上限为 1472，同时受对端 `max_udp_payload_size` 限制。操作系统无法关闭分片时保持 1200。

单次探测失败不影响业务拥塞窗口。连续三次探测超时后缩小搜索区间。若发送时系统报告包过大，或三个独立的大包丢失批次之间没有更新的大包确认、同一大包连续三次丢失、连续两次 PTO 仍遇到过大的包，退回 1200 并重分割已排队的数据，保留流偏移与 FIN。冷却 30 秒后允许重新探测。切换地址时从 1200 重新探测。

## 连接迁移、丢包与换钥

每个 worker 按服务端 CID 查表。收到来自新地址且通过认证的 1-RTT 包后，连接单独记录该地址的探测预算。地址验证前发往该地址的探测流量不超过所收字节的三倍。收到匹配的 PATH_RESPONSE，且最近的非探测包来自新地址后，切换地址并重置 RTT、拥塞窗口和 MTU。包号、加密状态和流偏移保留。每条连接同时验证一个候选地址，外部负载均衡器仍需保持 CID 路由。

发送队列和在途包分开管理。每个包号空间保留 512 位收包历史，ACK 按包号降序编码，优先报告最近的区间。与最大已确认包相差至少 3 个包号，或早于已确认包且在途时间达到最近 RTT 和平滑 RTT 较大值的 9/8 时，判定为丢包。探测计时分别使用各空间最近一次发送时间，优先处理已知丢包截止时间，只在应用数据空间计入对端最大 ACK 延迟。收到首个通过认证的 Handshake 包后释放 Initial 空间。

PTO 到期会用新包号探测，优先携带未确认的帧。原包与探测包分别计入在途字节，任一副本获确认就停止重发对应帧。路径 MTU 降低导致拆帧时，重传责任转交给新分段。仅在实际发送成功后增加退避次数，单次超时不会缩小拥塞窗口。慢启动按确认字节增长，拥塞避免使用 [CUBIC](https://www.rfc-editor.org/rfc/rfc9438.html)。首次检测到丢包时将窗口降至原来的 70%，下限为两个已确认大小的数据报。拥塞避免按确认字节累计定点增量，应用空闲时暂停曲线计时。平滑 RTT 达到 3 毫秒后按窗口和 RTT 控制发送节奏。每次恢复期间只减一次窗口，持续拥塞的判定限于同一包号空间内的连续丢包。

每个监听器分别为发送包和 STREAM、CRYPTO 重组块设置 64 MiB 上限，按实际结构体大小计费。每个监听器最多缓存 128 个空闲发送包和 64 个空闲接收块。对象归还前清空载荷，所有连接共用，优先复用再分配。活跃发送包达到预算的 75% 后，按连接限制新写入并优先释放空闲包。每个连接常规写入队列上限 512 包，重分段和控制包可临时使用额外空间。接收侧达到上限时，已分配块仍可补齐，需要新块的连接会关闭。这些限制不含握手消息副本、应用层缓冲和连接对象。

连接、双向流和单向流的初始接收窗口分别为 1 MiB、256 KiB 和 64 KiB。应用在一个平滑 RTT 内读完半窗时，目标窗口翻倍，最大 16 MiB。耗时达到四个平滑 RTT，或监听器的接收块使用率达到 75%，目标窗口减半，最低回到初始值。缩小窗口只推迟后续额度发放，已通告的偏移量保持有效。丢弃的请求体会返还连接额度，不计入读取速度。每释放 16 条双向流补发 MAX_STREAMS，最多同时保留 64 个请求流和 8 条对端单向流。

QUIC 在同一代密钥发送约 2²¹ 个包后尝试自动换钥。也可调用 `conn.update_keys()`。只有握手完成且上一代已确认时才会成功。旧接收密钥最多保留 3 个 PTO，包号连续，头部保护密钥不变。详见 [RFC 9001 第 6 节](https://www.rfc-editor.org/rfc/rfc9001.html#section-6)。

可在仓库根目录运行独立状态机测试。覆盖 1200 至 1472 间的每个整数上限、对端约束、延迟确认和回退冷却。

```sh
cc -std=c11 -Wall -Wextra -Werror quic/tests/pmtu.c -o /tmp/quic-mtu
/tmp/quic-mtu
```

在 macOS 和 Linux 上还可运行换钥、CID、地址验证、流重组、窗口回补及丢包恢复测试。

```sh
link=-Wl,--gc-sections
if [ "$(uname)" = Darwin ]; then link=-Wl,-dead_strip; fi
cc -std=c11 -O2 -ffunction-sections -fdata-sections -D_DEFAULT_SOURCE \
  -I"$(dirname "$(command -v moon)")/../include" "$link" -fsanitize=address,undefined \
  quic/tests/transport.c quic/path.c quic/stream.c quic/recovery.c \
  tls13/handshake.c crypto/native/backend.c -o /tmp/quic-transport
/tmp/quic-transport
cc -std=c11 -D_DEFAULT_SOURCE -O2 -fsanitize=address,undefined \
  quic/tests/receive_budget.c quic/stream.c -o /tmp/quic-budget && /tmp/quic-budget
for test in cubic scheduler udp_batch; do
  cc -std=c11 -D_DEFAULT_SOURCE -O2 -fsanitize=address,undefined \
    "quic/tests/$test.c" -o "/tmp/quic-$test" && "/tmp/quic-$test"
done
```

### 证书有效期与恢复

在 macOS 或 Linux 的仓库根目录执行。测试为独立进程注入模拟时钟，验证尚未生效、刚好生效、过期、重新加载成功时的握手选证行为。

```sh
mkdir -p _build
case $(uname -s) in
  Darwin) strip_unused=-Wl,-dead_strip ;;
  Linux) strip_unused=-Wl,--gc-sections ;;
esac
cc -O1 -g -ffunction-sections -fsanitize=address,undefined -Dtime=simulated_clock \
  -I"$(dirname "$(command -v moon)")/../include" tls13/tests/expiry.c \
  tls13/record.c tls13/generate.c tls13/identity.c tls13/source_files.c \
  crypto/native/backend.c x509/platform.c x509/store.c "$strip_unused" -o _build/tls-expiry
_build/tls-expiry
```

## 验证范围

实现参考 [TLS 1.3](https://www.rfc-editor.org/rfc/rfc8446.html)、[QUIC v1](https://www.rfc-editor.org/rfc/rfc9000.html) 和 [QUIC 包保护](https://www.rfc-editor.org/rfc/rfc9001.html)。丢包恢复参考 [RFC 9002](https://www.rfc-editor.org/rfc/rfc9002.html)、[iroh 的 noq](https://github.com/n0-computer/noq/tree/d7a1a35b958845b1c09ea8d8b3f3e82abcd2e740/noq-proto/src/connection) 和 [Quinn](https://github.com/quinn-rs/quinn/tree/60ea3b53078a9285d645ca65d677fa91da139061/quinn-proto/src/connection)，构建无需 Rust。当前为实验性子集，未实现 ECN 拥塞反馈、会话恢复和 0-RTT。协议互操作和已知向量测试不能替代独立密码学及协议审计。

[HTTP 适配与回环测量](../hio/http/README.md)
