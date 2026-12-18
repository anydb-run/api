///|
/// Dedicated Valkey Pub/Sub client supporting exact binary channel/pattern/shard
/// payloads, RESP3 `Push` & RESP2 `Array` delivery, and automatic resubscription
/// across transport loss.

///|
/// Message received from a Valkey Pub/Sub channel, pattern, or sharded channel subscription.
#derive(Eq, Debug)
pub struct PubSubMessage {
  channel : Bytes
  pattern : Bytes?
  payload : Bytes
}

///|
/// Decode `channel` as lossy UTF-8 text.
pub fn PubSubMessage::channel_text(self : PubSubMessage) -> String {
  @utf8.decode_lossy(self.channel)
}

///|
/// Decode `pattern` as lossy UTF-8 text, if this message arrived via `PSUBSCRIBE`.
pub fn PubSubMessage::pattern_text(self : PubSubMessage) -> String? {
  self.pattern.map(p => @utf8.decode_lossy(p))
}

///|
/// Decode `payload` as lossy UTF-8 text.
pub fn PubSubMessage::payload_text(self : PubSubMessage) -> String {
  @utf8.decode_lossy(self.payload)
}

///|
/// Dedicated Valkey Pub/Sub client supporting exact binary topics and automatic resubscription.
pub struct PubSub {
  priv conf : Config
  priv mut transport : &@net.Transport
  priv mut decoder : @vk_proto.Decoder
  priv mut frames : @deque.Deque[@vk_proto.Resp]
  priv sub_channels : Map[Bytes, Bool]
  priv psub_patterns : Map[Bytes, Bool]
  priv ssub_channels : Map[Bytes, Bool]
  priv auto_reconnect : Bool
  priv mut closed : Bool
}

///|
async fn write_commands(
  transport : &@net.Transport,
  commands : Array[Array[@vk_proto.Arg]],
) -> Unit raise VkError {
  let buf = @buf.ByteBuf(capacity=64)
  @vk_proto.encode_pipeline_into(buf, commands)
  transport.write(buf.view()) catch {
    err => raise as_vk_error(err)
  }
}

///|
/// The three subscription kinds with their tracked sets.
fn PubSub::subscription_sets(
  self : PubSub,
) -> Array[(String, Map[Bytes, Bool])] {
  [
    ("SUBSCRIBE", self.sub_channels),
    ("PSUBSCRIBE", self.psub_patterns),
    ("SSUBSCRIBE", self.ssub_channels),
  ]
}

///|
async fn PubSub::resubscribe_all(self : PubSub) -> Unit raise VkError {
  let batch : Array[Array[@vk_proto.Arg]] = []
  for entry in self.subscription_sets() {
    let (cmd, set) = entry
    if !set.is_empty() {
      let args : Array[@vk_proto.Arg] = [Text(cmd)]
      for item, _ in set {
        args.push(Bytes(item))
      }
      batch.push(args)
    }
  }
  if !batch.is_empty() {
    write_commands(self.transport, batch)
  }
}

///|
async fn read_one_frame(
  transport : &@net.Transport,
  dec : @vk_proto.Decoder,
  frames : @deque.Deque[@vk_proto.Resp],
) -> @vk_proto.Resp raise VkError {
  while frames.is_empty() {
    let chunk = transport.read() catch { err => raise as_vk_error(err) }
    match chunk {
      Some(data) =>
        for r in (dec.feed(data) catch { RespError(m) => raise Protocol(m) }) {
          frames.push_back(r)
        }
      None => raise Closed
    }
  }
  frames.pop_front().unwrap()
}

///|
async fn PubSub::connect_with_timeout(
  transport : &@net.Transport,
  conf : Config,
  auto_reconnect~ : Bool = true,
  handshake_timeout_ms~ : Int32 = conf.connect_timeout_ms,
) -> PubSub raise VkError {
  errdefer transport.close()
  let dec = @vk_proto.Decoder()
  let q : @deque.Deque[@vk_proto.Resp] = Deque([])
  with_optional_timeout(handshake_timeout_ms, () => {
    let hello = @vk_proto.hello_args(
      username=conf.username,
      password=conf.password,
      client_name=conf.client_name,
    )
    write_commands(transport, [hello])
    let reply = read_one_frame(transport, dec, q)
    if reply.error_message() is Some(msg) {
      if !is_hello_unsupported(msg) {
        raise Server(msg)
      }
      let fallback = resp2_fallback_commands(conf)
      if !fallback.is_empty() {
        write_commands(transport, fallback)
        for _ in 0..<fallback.length() {
          if read_one_frame(transport, dec, q).error_message() is Some(m) {
            raise Server(m)
          }
        }
      }
    }
  }) catch {
    err => raise as_vk_error(err)
  }
  {
    conf,
    transport,
    decoder: dec,
    frames: q,
    sub_channels: Map([]),
    psub_patterns: Map([]),
    ssub_channels: Map([]),
    auto_reconnect,
    closed: false,
  }
}

///|
/// Connect a dedicated Pub/Sub subscriber directly over `transport`.
pub async fn PubSub::connect_with(
  transport : &@net.Transport,
  conf : Config,
  auto_reconnect~ : Bool = true,
) -> PubSub raise VkError {
  PubSub::connect_with_timeout(
    transport,
    conf,
    auto_reconnect~,
    handshake_timeout_ms=conf.connect_timeout_ms,
  )
}

///|
async fn PubSub::dial_and_connect(
  conf : Config,
  auto_reconnect~ : Bool = true,
) -> PubSub raise VkError {
  let (tr, hs_timeout) = @net.dial_budget(
    conf.host,
    conf.port,
    tls=conf.tls,
    tls_config=conf.tls_config,
    timeout_ms=conf.connect_timeout_ms,
    dialer=conf.dialer,
  ) catch {
    err => raise as_vk_error(err)
  }
  PubSub::connect_with_timeout(
    tr,
    conf,
    auto_reconnect~,
    handshake_timeout_ms=hs_timeout,
  )
}

///|
/// Dial and connect a dedicated `PubSub` subscriber.
pub async fn PubSub::connect(
  conf : Config,
  auto_reconnect~ : Bool = true,
) -> PubSub raise VkError {
  PubSub::dial_and_connect(conf, auto_reconnect~)
}

///|
/// Return whether this `PubSub` client is closed or its transport dropped without auto-reconnect.
pub fn PubSub::is_closed(self : PubSub) -> Bool {
  self.closed || (!self.auto_reconnect && self.transport.is_closed())
}

///|
/// Close the `PubSub` client and its underlying transport.
pub fn PubSub::close(self : PubSub) -> Unit {
  if !self.closed {
    self.closed = true
    self.transport.close()
  }
}

///|
/// Send `cmd items..` and update `set`. Subscribing to nothing is a no-op;
/// unsubscribing from nothing unsubscribes from everything of that kind.
async fn PubSub::send_subscription(
  self : PubSub,
  cmd : String,
  set : Map[Bytes, Bool],
  items : Array[Bytes],
  subscribe~ : Bool,
) -> Unit raise VkError {
  if subscribe && items.is_empty() {
    return
  }
  if items.is_empty() {
    set.clear()
  }
  let args : Array[@vk_proto.Arg] = Array(capacity=items.length() + 1)
  args.push(Text(cmd))
  for item in items {
    if subscribe {
      set[item] = true
    } else {
      set.remove(item)
    }
    args.push(Bytes(item))
  }
  write_commands(self.transport, [args])
}

///|
/// Subscribe to exact binary channel names (`SUBSCRIBE`).
pub async fn PubSub::subscribe_bytes(
  self : PubSub,
  channels : Array[Bytes],
) -> Unit raise VkError {
  self.send_subscription(
    "SUBSCRIBE",
    self.sub_channels,
    channels,
    subscribe=true,
  )
}

///|
/// Subscribe to exact UTF-8 channel names (`SUBSCRIBE`).
pub async fn PubSub::subscribe(
  self : PubSub,
  channels : Array[String],
) -> Unit raise VkError {
  self.subscribe_bytes(channels.map(s => @utf8.encode(s)))
}

///|
/// Subscribe to binary glob patterns (`PSUBSCRIBE`).
pub async fn PubSub::psubscribe_bytes(
  self : PubSub,
  patterns : Array[Bytes],
) -> Unit raise VkError {
  self.send_subscription(
    "PSUBSCRIBE",
    self.psub_patterns,
    patterns,
    subscribe=true,
  )
}

///|
/// Subscribe to UTF-8 glob patterns (`PSUBSCRIBE`).
pub async fn PubSub::psubscribe(
  self : PubSub,
  patterns : Array[String],
) -> Unit raise VkError {
  self.psubscribe_bytes(patterns.map(s => @utf8.encode(s)))
}

///|
/// Subscribe to binary sharded Pub/Sub channels (`SSUBSCRIBE`).
pub async fn PubSub::ssubscribe_bytes(
  self : PubSub,
  channels : Array[Bytes],
) -> Unit raise VkError {
  self.send_subscription(
    "SSUBSCRIBE",
    self.ssub_channels,
    channels,
    subscribe=true,
  )
}

///|
/// Subscribe to UTF-8 sharded Pub/Sub channels (`SSUBSCRIBE`).
pub async fn PubSub::ssubscribe(
  self : PubSub,
  channels : Array[String],
) -> Unit raise VkError {
  self.ssubscribe_bytes(channels.map(s => @utf8.encode(s)))
}

///|
/// Unsubscribe from exact binary channel names, or all channels if `channels` is empty (`UNSUBSCRIBE`).
pub async fn PubSub::unsubscribe_bytes(
  self : PubSub,
  channels : Array[Bytes],
) -> Unit raise VkError {
  self.send_subscription(
    "UNSUBSCRIBE",
    self.sub_channels,
    channels,
    subscribe=false,
  )
}

///|
/// Unsubscribe from exact UTF-8 channel names, or all channels if `channels` is empty (`UNSUBSCRIBE`).
pub async fn PubSub::unsubscribe(
  self : PubSub,
  channels : Array[String],
) -> Unit raise VkError {
  self.unsubscribe_bytes(channels.map(s => @utf8.encode(s)))
}

///|
/// Unsubscribe from binary glob patterns, or all patterns if `patterns` is empty (`PUNSUBSCRIBE`).
pub async fn PubSub::punsubscribe_bytes(
  self : PubSub,
  patterns : Array[Bytes],
) -> Unit raise VkError {
  self.send_subscription(
    "PUNSUBSCRIBE",
    self.psub_patterns,
    patterns,
    subscribe=false,
  )
}

///|
/// Unsubscribe from UTF-8 glob patterns, or all patterns if `patterns` is empty (`PUNSUBSCRIBE`).
pub async fn PubSub::punsubscribe(
  self : PubSub,
  patterns : Array[String],
) -> Unit raise VkError {
  self.punsubscribe_bytes(patterns.map(s => @utf8.encode(s)))
}

///|
/// Unsubscribe from binary sharded channels, or all sharded channels if `channels` is empty (`SUNSUBSCRIBE`).
pub async fn PubSub::sunsubscribe_bytes(
  self : PubSub,
  channels : Array[Bytes],
) -> Unit raise VkError {
  self.send_subscription(
    "SUNSUBSCRIBE",
    self.ssub_channels,
    channels,
    subscribe=false,
  )
}

///|
/// Unsubscribe from UTF-8 sharded channels, or all sharded channels if `channels` is empty (`SUNSUBSCRIBE`).
pub async fn PubSub::sunsubscribe(
  self : PubSub,
  channels : Array[String],
) -> Unit raise VkError {
  self.sunsubscribe_bytes(channels.map(s => @utf8.encode(s)))
}

///|
fn decode_pubsub_frame(frame : @vk_proto.Resp) -> PubSubMessage? {
  let items = match frame {
    Push(arr) | Array(arr) => arr
    _ => return None
  }
  if items.is_empty() {
    return None
  }
  let kind = items[0].as_text().unwrap_or("")
  match kind {
    "message" | "smessage" =>
      if items.length() >= 3 {
        if (items[1].as_bytes(), items[2].as_bytes()) is (Some(ch), Some(body)) {
          Some({ channel: ch, pattern: None, payload: body, })
        } else {
          None
        }
      } else {
        None
      }
    "pmessage" =>
      if items.length() >= 4 {
        if (items[1].as_bytes(), items[2].as_bytes(), items[3].as_bytes())
          is (Some(pat), Some(ch), Some(body)) {
          Some({ channel: ch, pattern: Some(pat), payload: body, })
        } else {
          None
        }
      } else {
        None
      }
    _ => None
  }
}

///|
async fn PubSub::reconnect_transport(self : PubSub) -> Unit raise VkError {
  self.transport.close()
  if self.closed {
    raise Closed
  }
  let mut delay_ms = 20
  for ;; {
    if self.closed {
      raise Closed
    }
    try {
      let new_sub = PubSub::dial_and_connect(
        self.conf,
        auto_reconnect=self.auto_reconnect,
      )
      let mut attached = false
      errdefer (if !attached { new_sub.transport.close() })
      if self.closed {
        raise Closed
      }
      attached = true
      self.transport = new_sub.transport
      self.decoder = new_sub.decoder
      self.frames = new_sub.frames
      errdefer self.transport.close()
      self.resubscribe_all()
      return
    } catch {
      err => {
        if self.closed {
          raise Closed
        }
        ignore(err)
        @exec.sleep(delay_ms)
        if delay_ms < 1000 {
          delay_ms = if delay_ms * 2 > 1000 { 1000 } else { delay_ms * 2 }
        }
      }
    }
  }
}

///|
/// Await the next published message, transparently skipping subscription
/// acknowledgements and re-subscribing after socket drops when `auto_reconnect=true`.
pub async fn PubSub::next_message(self : PubSub) -> PubSubMessage raise VkError {
  for ;; {
    if self.closed {
      raise Closed
    }
    while self.frames.pop_front() is Some(frame) {
      if frame.error_message() is Some(msg) {
        raise Server(msg)
      }
      if decode_pubsub_frame(frame) is Some(msg) {
        return msg
      }
    }
    let chunk_res : Result[Bytes?, VkError] = Ok(self.transport.read()) catch {
      err => Err(as_vk_error(err))
    }
    match chunk_res {
      Ok(Some(data)) => {
        let parsed = self.decoder.feed(data) catch {
          RespError(m) => raise Protocol(m)
        }
        for r in parsed {
          self.frames.push_back(r)
        }
      }
      Ok(None) =>
        if !self.closed && self.auto_reconnect {
          self.reconnect_transport()
        } else {
          raise Closed
        }
      Err(err) =>
        if !self.closed && self.auto_reconnect {
          self.reconnect_transport()
        } else {
          raise err
        }
    }
  }
}
