// Verified benchmark data from `blake3/bench` (`@blake3` vs Rust `blake3 1.8.9` & `b3_tree`)
export const BLAKE3_HOST_LI = [
  [
    'Native · ARM64',
    'Apple M2 Max · 8-chunk NEON · release',
    [
      ['hash_64b', '64 B', [0.0977, 0.0744, 0.0642], 64],
      ['hash_1k', '1 KiB', [1.309, 1.153, 1.1], 1024],
      ['hash_16k', '16 KiB', [6.29, 8.832, 5.735], 16384],
      ['hash_64k', '64 KiB', [24.89, 35.42, 22.41], 65536],
      ['hash_1m', '1 MiB', [406.21, 562.59, 357.39], 1048576],
      ['hash_4m', '4 MiB', [1618.18, 2256.33, 1441.7], 4194304],
      [
        'hash_blocks_4m',
        'hash_blocks (4 MiB)',
        [1616.49, null, 1434.29],
        4194304
      ],
      ['merge_root', 'merge_root (64 blocks)', [2.813, null, 1.478], 2048]
    ],
    'ARM'
  ],
  [
    'Native · x86_64',
    'AMD Ryzen AI Max+ 395 · 16-chunk AVX-512 · release',
    [
      ['hash_64b', '64 B', [0.1833, 0.0934, 0.0847], 64],
      ['hash_1k', '1 KiB', [3.895, 1.901, 1.814], 1024],
      ['hash_16k', '16 KiB', [3.198, 2.649, 3.565], 16384],
      ['hash_64k', '64 KiB', [11.12, 9.669, 9.151], 65536],
      ['hash_1m', '1 MiB', [179.96, 149.16, 143.61], 1048576],
      ['hash_4m', '4 MiB', [779.65, 598.37, 563.67], 4194304],
      ['hash_blocks_4m', 'hash_blocks (4 MiB)', [745.91, null, 574.7], 4194304],
      ['merge_root', 'merge_root (64 blocks)', [2.498, null, 0.858], 2048]
    ],
    'x86'
  ],
  [
    'Wasm-GC · ARM64',
    'Apple M2 Max · moonrun --release --target wasm-gc',
    [
      ['hash_64b', '64 B', [0.1899, 0.0744, 0.0642], 64],
      ['hash_1k', '1 KiB', [1.916, 1.153, 1.1], 1024],
      ['hash_16k', '16 KiB', [31.44, 8.832, 5.735], 16384],
      ['hash_64k', '64 KiB', [123.5, 35.42, 22.41], 65536],
      ['hash_1m', '1 MiB', [1977.39, 562.59, 357.39], 1048576],
      ['hash_4m', '4 MiB', [7981.26, 2256.33, 1441.7], 4194304],
      [
        'hash_blocks_4m',
        'hash_blocks (4 MiB)',
        [8016.09, null, 1434.29],
        4194304
      ],
      ['merge_root', 'merge_root (64 blocks)', [7.083, null, 1.478], 2048]
    ]
  ],
  [
    'Wasm-GC · x86_64',
    'Ryzen AI Max+ 395 · moonrun wasm-gc',
    [
      ['hash_64b', '64 B', [0.237, 0.0934, 0.0847], 64],
      ['hash_1k', '1 KiB', [2.657, 1.901, 1.814], 1024],
      ['hash_16k', '16 KiB', [43.7, 2.649, 3.565], 16384],
      ['hash_64k', '64 KiB', [215.11, 9.669, 9.151], 65536],
      ['hash_1m', '1 MiB', [2698.08, 149.16, 143.61], 1048576],
      ['hash_4m', '4 MiB', [10816.64, 598.37, 563.67], 4194304],
      [
        'hash_blocks_4m',
        'hash_blocks (4 MiB)',
        [11759.43, null, 574.7],
        4194304
      ],
      ['merge_root', 'merge_root (64 blocks)', [10.339, null, 0.858], 2048]
    ]
  ]
]
