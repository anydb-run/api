// Verified benchmark data from `ihash/bench` (`@ihash` vs Rust `ihash 0.2.5` & `@builtin.Hasher`)
export const IHASH_HOST_LI = [
  [
    'Native · ARM64',
    'Apple M2 Max · ARMv8 Crypto · release',
    [
      ['hash_16b', 'hash64 (16 B)', [0.0036, 0.0012, 0.0108], 16],
      ['hash_64b', 'hash64 (64 B)', [0.0045, 0.0019, 0.0186], 64],
      ['hash_256b', 'hash64 (256 B)', [0.0063, 0.0036, 0.0978], 256],
      ['hash_1k', 'hash64 (1 KiB)', [0.0141, 0.0102, 0.5039], 1024],
      ['hash_16k', 'hash64 (16 KiB)', [0.1333, 0.1248, 8.5913], 16384],
      ['hash_1m', 'hash64 (1 MiB)', [11.75, 11.82, 559.0], 1048576],
      ['stream_1m', 'Stream::fill (1 MiB)', [24.16, 27.24, null], 1048576]
    ],
    'ARM'
  ],
  [
    'Native · x86_64',
    'Ryzen AI Max+ 395 · AVX-512 VAES / AES-NI',
    [
      ['hash_16b', 'hash64 (16 B)', [0.0064, 0.0027, 0.0159], 16],
      ['hash_64b', 'hash64 (64 B)', [0.0106, 0.0027, 0.0266], 64],
      ['hash_256b', 'hash64 (256 B)', [0.0069, 0.0044, 0.1009], 256],
      ['hash_1k', 'hash64 (1 KiB)', [0.0099, 0.0092, 0.4762], 1024],
      ['hash_16k', 'hash64 (16 KiB)', [0.1039, 0.0983, 6.9856], 16384],
      ['hash_1m', 'hash64 (1 MiB)', [9.73, 13.36, 617.85], 1048576],
      ['stream_1m', 'Stream::fill (1 MiB)', [11.24, 10.98, null], 1048576]
    ],
    'x86'
  ],
  [
    'Wasm-GC · ARM64',
    'Apple M2 Max · moonrun --release --target wasm-gc',
    [
      ['hash_16b', 'hash64 (16 B)', [0.0367, 0.0012, 0.0121], 16],
      ['hash_64b', 'hash64 (64 B)', [0.1383, 0.0019, 0.0306], 64],
      ['hash_256b', 'hash64 (256 B)', [0.285, 0.0036, 0.1289], 256],
      ['hash_1k', 'hash64 (1 KiB)', [1.3077, 0.0102, 0.5487], 1024],
      ['hash_16k', 'hash64 (16 KiB)', [18.51, 0.1248, 9.0394], 16384],
      ['hash_1m', 'hash64 (1 MiB)', [1149.56, 11.82, 571.24], 1048576],
      ['stream_1m', 'Stream::fill (1 MiB)', [1489.71, 27.24, null], 1048576]
    ]
  ],
  [
    'Wasm-GC · x86_64',
    'Ryzen AI Max+ 395 · moonrun wasm-gc',
    [
      ['hash_16b', 'hash64 (16 B)', [0.0481, 0.0027, 0.018], 16],
      ['hash_64b', 'hash64 (64 B)', [0.198, 0.0027, 0.0413], 64],
      ['hash_256b', 'hash64 (256 B)', [0.3673, 0.0044, 0.1375], 256],
      ['hash_1k', 'hash64 (1 KiB)', [1.7323, 0.0092, 0.5279], 1024],
      ['hash_16k', 'hash64 (16 KiB)', [23.35, 0.0983, 8.9228], 16384],
      ['hash_1m', 'hash64 (1 MiB)', [1451.84, 13.36, 651.24], 1048576],
      ['stream_1m', 'Stream::fill (1 MiB)', [1825.74, 10.98, null], 1048576]
    ]
  ]
]
