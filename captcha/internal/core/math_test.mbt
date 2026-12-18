///|
fn assert_close(got : Double, want : Double, tol : Double) -> Unit raise {
  let diff = (got - want).abs()
  assert_true(diff <= tol, msg="got=\{got}, want=\{want}, diff=\{diff}")
}

///|
test "fast_sin, fast_cos, fast_exp, and wheel_rgb accuracy" {
  // Known exact trig points
  assert_close(@core.fast_sin(0.0), 0.0, 1.0e-12)
  assert_close(@core.fast_cos(0.0), 1.0, 1.0e-10)
  assert_close(@core.fast_sin(@core.PI / 2.0), 1.0, 1.0e-9)
  assert_close(@core.fast_sin(-@core.PI / 2.0), -1.0, 1.0e-9)
  assert_close(@core.fast_sin(@core.PI / 6.0), 0.5, 1.0e-9)
  assert_close(@core.fast_cos(@core.PI / 3.0), 0.5, 1.0e-9)
  assert_close(@core.fast_sin(100.0 * @core.TAU + 0.5), 0.4794255386, 1.0e-8)
  assert_close(@core.fast_cos(-5.25), 0.5120854772, 1.0e-8)

  // Exponential points and overflow/underflow guards
  assert_close(@core.fast_exp(0.0), 1.0, 1.0e-12)
  assert_close(@core.fast_exp(1.0), 2.718281828459, 1.0e-8)
  assert_close(@core.fast_exp(-4.5), 0.011108996538, 1.0e-9)
  assert_close(@core.fast_exp(-6.0), 0.0024787521767, 1.0e-9)
  assert_eq(@core.fast_exp(-800.0), 0.0)
  assert_true(@core.fast_exp(800.0).is_pos_inf())

  let (r, g, b) = @core.wheel_rgb(0.0)
  assert_true((r - 1.0F).abs() < 1.0e-5F)
  assert_true((g - 0.25F).abs() < 1.0e-5F)
  assert_true((b - 0.25F).abs() < 1.0e-5F)
}
