///|
/// Full-duplex demand-driven Leader-Follower pipelining core for Valkey RESP3
/// built on shared `@conn.Pipeline`.

///|
const MAX_PUSH_QUEUE : Int32 = 256

///|
priv struct VkReq {
  expected : Int32
  replies : Array[@vk_proto.Resp]
}

///|
priv struct VkPipeline {
  conn : @conn.Pipeline[VkReq, Array[@vk_proto.Resp]]
  pushes : @exec.Queue[@vk_proto.Resp]
  push_cond : @exec.Cond
  cmd_timeout_ms : Int32
  host_label : String
  on_cmd : ((String, Int64, Bool) -> Unit)?
}

///|
fn VkPipeline::new(
  transport : &@net.Transport,
  cmd_timeout_ms : Int32,
  auto_pipeline~ : Bool = true,
  auto_pipeline_limit~ : Int32 = @conn.WRITE_COALESCE_LIMIT,
  host_label~ : String = "",
  on_cmd~ : ((String, Int64, Bool) -> Unit)? = None,
) -> VkPipeline {
  let decoder = @vk_proto.Decoder()
  let decoded : @deque.Deque[@vk_proto.Resp] = Deque([])
  let pushes : @exec.Queue[@vk_proto.Resp] = @exec.Queue()
  let push_cond = @exec.Cond()
  let codec : @conn.Codec[VkReq, Array[@vk_proto.Resp]] = {
    feed: chunk => {
      let parsed = decoder.feed(chunk) catch {
        RespError(msg) => raise Protocol(msg)
      }
      for r in parsed {
        match r {
          Push(_) as push => {
            while pushes.length() >= MAX_PUSH_QUEUE {
              ignore(pushes.try_get())
            }
            pushes.put(push)
            push_cond.broadcast()
          }
          other => decoded.push_back(other)
        }
      }
    },
    step: req => {
      while decoded.pop_front() is Some(resp) {
        req.replies.push(resp)
        if req.replies.length() >= req.expected {
          return Done(req.replies)
        }
      }
      NeedMore
    },
    on_fatal: _err => {
      pushes.close()
      push_cond.broadcast()
    },
  }
  let coalesce_limit = if auto_pipeline { auto_pipeline_limit } else { 0 }
  let conn = @conn.Pipeline(
    transport,
    codec,
    closed_error=() => Closed,
    map_net_error=e => as_vk_error(e),
    coalesce_limit~,
  )
  { conn, pushes, push_cond, cmd_timeout_ms, host_label, on_cmd, }
}

///|
fn VkPipeline::is_closed(self : VkPipeline) -> Bool {
  self.conn.is_closed()
}

///|
fn VkPipeline::fail_all(self : VkPipeline, err : VkError) -> Unit {
  self.pushes.close()
  self.push_cond.broadcast()
  self.conn.fail_all(err)
}

///|
async fn VkPipeline::execute_encoded(
  self : VkPipeline,
  encode : (@buf.ByteBuf) -> Unit,
  expected : Int32,
  bypass_tx_gate~ : Bool,
) -> Array[@vk_proto.Resp] raise VkError {
  if expected <= 0 {
    return []
  }
  let req : VkReq = { expected, replies: Array(capacity=expected), }
  self.conn.execute_with(
    encode,
    req,
    timeout_ms=self.cmd_timeout_ms,
    bypass_tx_gate~,
  ) catch {
    err => raise as_vk_error(err)
  }
}
