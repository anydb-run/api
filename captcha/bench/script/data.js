// Verified benchmark data from `captcha/bench/script/run.js` on Apple M2 Max & AMD Ryzen AI Max+ 395
export const CAP_LABEL = 0,
  CAP_NOTE = 1,
  CAP_RENDER_US = 2,
  CAP_WEBP_US = 3,
  CAP_TOTAL_US = 4,
  CAP_TARGET_US = 5,
  CAP_VERIFY_US = 6,
  CAP_BYTES = 7,
  // Each target tuple: [label, note, render_us, webp_us, total_gen_us, target_2r_us, verify_2r_us, round_bytes]
  CAP_HOST_LI = [
    [
      'ARM64 · Apple M2 Max',
      'NEON + C vs Rust captcha_verify & Wasm-GC',
      [
        [
          '@captcha Native',
          'Apple M2 Max · NEON + C',
          4735.4,
          14873.3,
          19608.7,
          0.49,
          0.6,
          249632
        ],
        [
          'Rust captcha_verify',
          'zenwebp 0.5.0 · Release',
          0,
          0,
          44835.7,
          0.28,
          0.3,
          233736
        ],
        [
          '@captcha Wasm-GC',
          'moonrun · Scalar/SWAR',
          7479.8,
          36992.2,
          44471.9,
          0.7,
          1.02,
          249632
        ]
      ],
      'ARM'
    ],
    [
      'x86_64 · Ryzen AI Max+ 395',
      'AVX2/SSE4.1 + C vs Rust captcha_verify & Wasm-GC',
      [
        [
          '@captcha Native',
          'Ryzen AI Max+ 395 · AVX2',
          11076.3,
          33670.9,
          44747.2,
          1.01,
          1.18,
          249632
        ],
        [
          'Rust captcha_verify',
          'zenwebp 0.5.0 · Release',
          0,
          0,
          62940.9,
          0.75,
          0.86,
          226558
        ],
        [
          '@captcha Wasm-GC',
          'moonrun · Scalar/SWAR',
          14583.4,
          57223.4,
          71806.8,
          1.1,
          1.44,
          249632
        ]
      ],
      'x86'
    ]
  ]
