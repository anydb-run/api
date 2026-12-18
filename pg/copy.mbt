///|
/// PostgreSQL `COPY IN` (`COPY ... FROM STDIN`) and `COPY OUT` (`COPY ... TO STDOUT`)
/// streaming support synchronized through `@conn.Pipeline::with_exclusive`.

///|
const COPY_IN_BATCH_BYTES : Int32 = 65536

///|
/// Stream `chunks` into PostgreSQL for `sql` (e.g. `"COPY t FROM STDIN"`).
/// Returns the affected row count reported by `CommandComplete`.
pub async fn Client::copy_in(
  self : Client,
  sql : String,
  chunks : ArrayView[Bytes],
) -> Int64 raise PgError {
  check_not_tx_control(sql)
  self.pipe.with_on_query(sql, () => {
    self.pipe.conn.with_exclusive(() => {
      let start_req = PgReq::new(CopyInStart)
      let done_req = PgReq::new(SimpleMulti)
      let mut copy_started = false
      // The connection stays usable only after a failure reported at
      // `ReadyForQuery` (`completed`); otherwise it is out of sync.
      errdefer {
        let in_sync = if copy_started {
          done_req.completed
        } else {
          start_req.completed
        }
        if !in_sync && !self.pipe.is_closed() {
          self.pipe.close()
        }
      }
      let timeout_ms = self.pipe.conf.query_timeout_ms
      let deadline_ms = if timeout_ms > 0 {
        @time.recent_ms() + timeout_ms.to_int64()
      } else {
        0L
      }
      let _ = self.pipe.execute_encoded(
        buf => @pg_proto.write_simple_query_into(buf, sql),
        start_req,
        bypass_tx_gate=true,
      )
      copy_started = true
      let batch = @buf.ByteBuf(capacity=COPY_IN_BATCH_BYTES)
      let tr = self.pipe.conn.transport()
      for chunk in chunks {
        @pg_proto.write_copy_data_into(batch, chunk)
        if batch.length() >= COPY_IN_BATCH_BYTES {
          let write_chunk = batch.view()
          let rem_ms = if timeout_ms > 0 {
            let left = deadline_ms - @time.recent_ms()
            if left <= 0L {
              raise Timeout
            }
            left.to_int()
          } else {
            0
          }
          with_optional_timeout(rem_ms, () => tr.write(write_chunk)) catch {
            err => raise as_pg_error(err)
          }
          batch.clear()
        }
      }
      let done_timeout = if timeout_ms > 0 {
        let left = deadline_ms - @time.recent_ms()
        if left <= 0L {
          raise Timeout
        }
        left.to_int()
      } else {
        0
      }
      let res = with_optional_timeout(done_timeout, () => {
        self.pipe.execute_encoded(
          out => {
            if !batch.is_empty() {
              out.write_bytesview(batch.view())
            }
            out.write_bytesview(@pg_proto.copy_done())
          },
          done_req,
          bypass_tx_gate=true,
        )
      })
      last_result(res).affected_rows
    }) catch {
      err => raise as_pg_error(err)
    }
  })
}

///|
/// Stream rows out of PostgreSQL for `sql` (e.g. `"COPY t TO STDOUT"`),
/// invoking `on_chunk` for each `CopyData` (`'d'`) frame.
/// Returns the exported row count reported by `CommandComplete`.
pub async fn Client::copy_out(
  self : Client,
  sql : String,
  on_chunk : (Bytes) -> Unit,
) -> Int64 raise PgError {
  check_not_tx_control(sql)
  self.pipe.with_on_query(sql, () => {
    let active : Ref[Bool] = { val: true, }
    defer {
      active.val = false
    }
    let res = self.pipe.execute_encoded(
      buf => @pg_proto.write_simple_query_into(buf, sql),
      PgReq::new(
        CopyOut,
        on_copy_chunk=Some(chunk => if active.val { on_chunk(chunk.to_owned()) }),
      ),
      bypass_tx_gate=false,
    )
    last_result(res).affected_rows
  })
}
