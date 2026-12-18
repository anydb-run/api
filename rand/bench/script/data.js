// Verified benchmark data from `rand/bench` (`@rand.Rng` vs `@random.Rand` vs Rust `fastrand 2.5.0`)
export const RAND_HOST_LI = [
  [
    'Native · ARM64',
    'Apple M2 Max · @ihash.Stream (ARMv8 Crypto) · release',
    [
      ['u64_1m', '1,000,000 x u64()', [2162.26, 7491.58, 388.44], 8000000],
      [
        'u32_range_1m',
        '1,000,000 x u32_range(100000)',
        [2713.0, 7662.02, 871.03],
        4000000
      ],
      ['f64_1m', '1,000,000 x f64()', [2253.18, 7680.86, 889.32], 8000000],
      ['fill_64k', 'fill_fixed (64 KiB)', [1.553, 62.953, 2.757], 65536],
      ['shuffle_10k', 'Fisher-Yates shuffle (10k)', [89.16, 83.11, 7.97], 40000]
    ],
    'ARM'
  ],
  [
    'Native · x86_64',
    'AMD Ryzen AI Max+ 395 · AVX-512 VAES · release',
    [
      ['u64_1m', '1,000,000 x u64()', [1435.57, 10617.46, 675.1], 8000000],
      [
        'u32_range_1m',
        '1,000,000 x u32_range(100000)',
        [1475.02, 11312.52, 1086.75],
        4000000
      ],
      ['f64_1m', '1,000,000 x f64()', [2209.1, 10213.35, 1357.23], 8000000],
      ['fill_64k', 'fill_fixed (64 KiB)', [0.676, 102.25, 5.638], 65536],
      [
        'shuffle_10k',
        'Fisher-Yates shuffle (10k)',
        [158.9, 200.35, 11.87],
        40000
      ]
    ],
    'x86'
  ],
  [
    'Wasm-GC · ARM64',
    'Apple M2 Max · moonrun --release --target wasm-gc',
    [
      ['u64_1m', '1,000,000 x u64()', [80805.13, 8589.03, null], 8000000],
      [
        'u32_range_1m',
        '1,000,000 x u32_range(100000)',
        [41869.17, 13047.42, null],
        4000000
      ],
      ['f64_1m', '1,000,000 x f64()', [81321.83, 7013.8, null], 8000000],
      ['fill_64k', 'fill_fixed (64 KiB)', [93.33, 87.6, null], 65536],
      [
        'shuffle_10k',
        'Fisher-Yates shuffle (10k)',
        [356.09, 154.32, null],
        40000
      ]
    ]
  ],
  [
    'Wasm-GC · x86_64',
    'Ryzen AI Max+ 395 · moonrun wasm-gc',
    [
      ['u64_1m', '1,000,000 x u64()', [114537.51, 13311.86, null], 8000000],
      [
        'u32_range_1m',
        '1,000,000 x u32_range(100000)',
        [57724.29, 19279.07, null],
        4000000
      ],
      ['f64_1m', '1,000,000 x f64()', [110718.06, 8501.77, null], 8000000],
      ['fill_64k', 'fill_fixed (64 KiB)', [119.91, 114.05, null], 65536],
      [
        'shuffle_10k',
        'Fisher-Yates shuffle (10k)',
        [1162.45, 240.14, null],
        40000
      ]
    ]
  ]
]
