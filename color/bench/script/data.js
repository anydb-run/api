// Verified benchmark data from `color/bench` (`@color` vs C `libwebp 1.6.0` SIMD)
export const COLOR_HOST_LI = [
  [
    'Native · ARM64',
    'Apple M2 Max · ARMv8 NEON · release',
    [
      [
        'rgb_to_yuv_512',
        '512x384 RGB8 -> YUV420 (590 KB)',
        [42.2, 218.65],
        589824
      ],
      [
        'rgba_to_yuv_1080p',
        '1080p RGBA8 -> YUV420 (8.3 MB)',
        [502.81, 4778.33],
        8294400
      ],
      [
        'yuv_to_rgb_512',
        '512x384 YUV420 -> RGB8 (590 KB)',
        [106.05, 101.62],
        589824
      ],
      [
        'yuv_to_rgba_1080p',
        '1080p YUV420 -> RGBA8 (8.3 MB)',
        [1076.7, 2716.11],
        8294400
      ]
    ],
    'ARM'
  ],
  [
    'Native · x86_64',
    'AMD Ryzen AI Max+ 395 · AVX2 / AVX-512 · release',
    [
      [
        'rgb_to_yuv_512',
        '512x384 RGB8 -> YUV420 (590 KB)',
        [125.09, 598.03],
        589824
      ],
      [
        'rgba_to_yuv_1080p',
        '1080p RGBA8 -> YUV420 (8.3 MB)',
        [1310.98, 8283.37],
        8294400
      ],
      [
        'yuv_to_rgb_512',
        '512x384 YUV420 -> RGB8 (590 KB)',
        [128.79, 232.16],
        589824
      ],
      [
        'yuv_to_rgba_1080p',
        '1080p YUV420 -> RGBA8 (8.3 MB)',
        [812.36, 2917.16],
        8294400
      ]
    ],
    'x86'
  ],
  [
    'Wasm-GC · ARM64',
    'Apple M2 Max · moonrun --release --target wasm-gc',
    [
      [
        'rgb_to_yuv_512',
        '512x384 RGB8 -> YUV420 (590 KB)',
        [406.25, 218.65],
        589824
      ],
      [
        'rgba_to_yuv_1080p',
        '1080p RGBA8 -> YUV420 (8.3 MB)',
        [4358.25, 4778.33],
        8294400
      ],
      [
        'yuv_to_rgb_512',
        '512x384 YUV420 -> RGB8 (590 KB)',
        [1100.73, 101.62],
        589824
      ],
      [
        'yuv_to_rgba_1080p',
        '1080p YUV420 -> RGBA8 (8.3 MB)',
        [12150.65, 2716.11],
        8294400
      ]
    ]
  ],
  [
    'Wasm-GC · x86_64',
    'AMD Ryzen AI Max+ 395 · moonrun --release --target wasm-gc',
    [
      [
        'rgb_to_yuv_512',
        '512x384 RGB8 -> YUV420 (590 KB)',
        [562.43, 598.03],
        589824
      ],
      [
        'rgba_to_yuv_1080p',
        '1080p RGBA8 -> YUV420 (8.3 MB)',
        [6040.87, 8283.37],
        8294400
      ],
      [
        'yuv_to_rgb_512',
        '512x384 YUV420 -> RGB8 (590 KB)',
        [1679.3, 232.16],
        589824
      ],
      [
        'yuv_to_rgba_1080p',
        '1080p YUV420 -> RGBA8 (8.3 MB)',
        [13950.11, 2917.16],
        8294400
      ]
    ]
  ]
]
