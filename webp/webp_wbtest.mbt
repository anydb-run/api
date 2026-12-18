///|
test "idct4x4 saturates large residuals without int16 wraparound" {
  let coeffs = FixedArray::make(16, 0)
  // Large positive DC / AC coefficients pushing residuals well past int16 max (32767)
  coeffs[0] = 300000
  let dst = FixedArray::make(16, b'\xc8')
  @imp.idct4x4_add(coeffs, 0, dst, 0, 4)
  for r in 0..<4 {
    for c in 0..<4 {
      assert_eq(dst[r * 4 + c], b'\xff')
    }
  }

  let dst_neg = FixedArray::make(16, b'\xc8')
  coeffs[0] = -300000
  @imp.idct4x4_add(coeffs, 0, dst_neg, 0, 4)
  for r in 0..<4 {
    for c in 0..<4 {
      assert_eq(dst_neg[r * 4 + c], b'\x00')
    }
  }

  let dst_dc = FixedArray::make(16, b'\x80')
  @imp.idct4x4_dc_add(100000, dst_dc, 0, 4)
  for r in 0..<4 {
    for c in 0..<4 {
      assert_eq(dst_dc[r * 4 + c], b'\xff')
    }
  }
  @imp.idct4x4_dc_add(-100000, dst_dc, 0, 4)
  for r in 0..<4 {
    for c in 0..<4 {
      assert_eq(dst_dc[r * 4 + c], b'\x00')
    }
  }
}
