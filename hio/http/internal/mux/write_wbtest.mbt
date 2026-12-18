///|
test "connection wakes do not extend a stalled stream's deadline" {
  @exec.run_test(() => {
    let wake = @exec.Cond()
    let mut credit = 0
    @exec.with_task_group(tg => {
      let stalled = tg.spawn(() => {
        try {
          ignore(wait_write(5, wake, () => credit))
          false
        } catch {
          @exec.TimeoutError => true
          err => raise err
        }
      })
      let unlimited = tg.spawn(() => wait_write(0, wake, () => credit))
      for _ in 0..<4 {
        @exec.sleep(2)
        wake.broadcast()
      }
      assert_true(stalled.try_wait() is Some(true))
      assert_true(unlimited.try_wait() is None)
      credit = 7
      wake.broadcast()
      assert_eq(unlimited.wait(), 7)
    })
  })
}
