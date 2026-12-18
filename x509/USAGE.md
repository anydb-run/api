# Native 证书验证

`anydb/api/x509` 只依赖仓库里的原生密码模块、系统接口和 MoonBit 标准库。可单独用于验证 TLS 服务端名称和证书链。它不处理 socket、HTTP 或 QUIC。Wasm GC 部署使用宿主平台的 TLS。

## 选择信任库

| 调用 | 行为 |
| --- | --- |
| `@x509.TrustStore::system()` | macOS 和 Windows 调用本机信任策略。Linux 按系统路径读取 PEM 根证书包 |
| `@x509.TrustStore::from_pem_file(path)` | 仅信任指定 PEM 文件里的证书 |
| `@x509.TrustStore::from_pem(text)` | 使用内存中的 PEM，可用于配置热更新或独立测试 |
| `@x509.empty` | 拒绝全部链，适合隔离测试 |

加载失败返回 `None`。显式配置失败时不要回退到系统库。Linux 优先使用非空的 `SSL_CERT_FILE`，否则按 [linux.h](trust/linux.h) 的顺序选择首个常规文件。只读一个发行版合并包，避免重复扫描符号链接。只有散装目录的发行版需提供合并包。当前文件上限为 1 MiB。

`root_count()` 返回已解析并去重的锚数量，系统策略没有枚举时返回 `None`。`skipped()` 统计无法解析的证书。需要完整覆盖时，将非零跳过数作为部署检查失败处理。系统包变更后，下一次 `system()` 会按文件元数据重新加载。每个 worker 可持有自己的快照，旧会话持有的引用仍然有效。避免在 worker 之间共享可变运行时状态。

```moonbit
fn verify_server(name : String, chain : ArrayView[Bytes]) -> Bool {
  guard @x509.TrustStore::system() is Some(roots) else { return false }
  roots.verify(name, chain)
}
```

`chain[0]` 为叶证书，其余项为 DER 中间证书。自研路径构建支持多余和乱序的中间证书。最多 10 张，含长度字段的输入合计最多 64 KiB，中间证书签名尝试上限为 24 次。签发者和主体按 DER 字节匹配。只信任本地配置的锚。已受信任的根证书可使用旧自签名，连接中的 SHA-1 签发链会被自研路径拒绝。

## 接入 TLS

```moonbit
fn open_client(host : String, roots : @x509.TrustStore) -> @tls13.Session? {
  @tls13.Session::client(host, trust=roots)
}
```

默认 `verify=true`。不传 `trust` 和 `ca_pem` 时自动选择系统信任。`ca_pem` 接受独立 PEM 路径。验证开启时两者互斥。hio 的 `TlsConfig.ca_pem_path` 对应文件路径，设置 `server_name` 时用该名称做 SNI 和证书身份验证。`Session::is_hybrid()` 在已完成 X25519MLKEM768 握手后返回真。证书签名仍使用经典算法。

## 扩展与限制

- 新系统通过 [platform.c](platform.c) 选择原生信任 API 或系统根包，统一实现 [平台接口](trust/platform.h)。macOS 禁用网络取证，Windows 限制为本地缓存，服务端应发送完整中间链。
- [解析](trust/chain.h)、[签名](trust/signature.h)、[策略](trust/policy.h) 和 [路径选择](store.c) 分开维护。签名覆盖 NIST P-256、P-384、P-521、RSA 2048/3072/4096，支持 SHA-256/384/512、RSA PKCS#1 v1.5 和指定同哈希 MGF1、等长盐的 PSS。服务端本地身份加载目前要求 P-256 密钥。
- 自研策略验证有效期、SAN、基本约束、路径长度、Key Usage 和服务端 EKU。DNS 使用 ASCII，国际域名需提前转为 A-label。通配符只匹配一层。IP 必须匹配 IP SAN。
- 不支持的关键扩展、名称约束及策略约束会被拒绝。尚无完整的 RFC 5280 策略树、在线吊销检查、AIA 下载或 CT 验证。未经过独立安全审计。

运行 `moon test --target native x509 tls13 hio/tls` 检查混合算法证书链、签名校验、信任隔离和 TLS 握手。
