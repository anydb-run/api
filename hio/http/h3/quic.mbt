///|
async fn send(
  self : @quic.Handle,
  data : BytesView,
  wake : @exec.Cond,
  timeout : Int32,
) -> Unit {
  let mut off = 0
  for ;; {
    let mut n = self.write(data[off:])
    if n == 0 {
      n = @mux.wait_write(timeout, wake, () => self.write(data[off:])) catch {
        err if err is @exec.TimeoutError => {
          // Releasing an unfinished request queues RESET_STREAM. The
          // connection and sibling request handles remain usable.
          self.close()
          raise err
        }
        err => raise err
      }
    }
    guard n > 0 else { fail("QUIC stream write") }
    off += n
    if off >= data.length() {
      break
    }
  }
}
