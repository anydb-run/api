// Verified benchmark data from `buf/bench` (`@buf` vs `@buffer.Buffer`)
export const BUF_HOST_LI = [
  [
    'Native · ARM64',
    'Apple M2 Max · aarch64 · release',
    [
      ['push_u32_le_4k', '1024 x push_u32_le (4 KiB)', [1.389, 0.807], 4096],
      ['push_u64_le_4k', '512 x push_u64_le (4 KiB)', [0.691, 0.695], 4096],
      [
        'push_bytes_64k',
        '16 x 4 KiB push_bytes (64 KiB)',
        [0.979, 0.981],
        65536
      ],
      [
        'frame_mux_4k',
        'RIFF header + 16 chunks + patch_u32',
        [0.213, 0.181],
        4188
      ],
      ['push_utf8_4k', '4096 ASCII push_utf8 (4 KiB)', [1.267, 3.55], 4096],
      ['find_byte_4k', 'ReadBuf::find_byte (4 KiB)', [0.106, 0.079], 4096],
      ['find_crlf_4k', 'ReadBuf::find_crlf (4 KiB)', [0.11, 0.121], 4096]
    ],
    'ARM'
  ],
  [
    'Native · x86_64',
    'AMD Ryzen AI Max+ 395 · x86_64 · release',
    [
      ['push_u32_le_4k', '1024 x push_u32_le (4 KiB)', [1.403, 1.632], 4096],
      ['push_u64_le_4k', '512 x push_u64_le (4 KiB)', [0.585, 1.637], 4096],
      [
        'push_bytes_64k',
        '16 x 4 KiB push_bytes (64 KiB)',
        [0.738, 0.814],
        65536
      ],
      [
        'frame_mux_4k',
        'RIFF header + 16 chunks + patch_u32',
        [0.148, 0.157],
        4188
      ],
      ['push_utf8_4k', '4096 ASCII push_utf8 (4 KiB)', [2.183, 4.026], 4096],
      ['find_byte_4k', 'ReadBuf::find_byte (4 KiB)', [0.051, 0.112], 4096],
      ['find_crlf_4k', 'ReadBuf::find_crlf (4 KiB)', [0.142, 0.204], 4096]
    ],
    'x86'
  ],
  [
    'Wasm-GC · ARM64',
    'Apple M2 Max · moonrun --release --target wasm-gc',
    [
      ['push_u32_le_4k', '1024 x push_u32_le (4 KiB)', [1.757, 2.205], 4096],
      ['push_u64_le_4k', '512 x push_u64_le (4 KiB)', [1.811, 1.917], 4096],
      [
        'push_bytes_64k',
        '16 x 4 KiB push_bytes (64 KiB)',
        [1.579, 1.577],
        65536
      ],
      [
        'frame_mux_4k',
        'RIFF header + 16 chunks + patch_u32',
        [0.234, 0.236],
        4188
      ],
      ['push_utf8_4k', '4096 ASCII push_utf8 (4 KiB)', [3.433, 11.232], 4096],
      ['find_byte_4k', 'ReadBuf::find_byte (4 KiB)', [1.473, 2.199], 4096],
      ['find_crlf_4k', 'ReadBuf::find_crlf (4 KiB)', [1.688, 2.278], 4096]
    ]
  ],
  [
    'Wasm-GC · x86_64',
    'AMD Ryzen AI Max+ 395 · moonrun --release --target wasm-gc',
    [
      ['push_u32_le_4k', '1024 x push_u32_le (4 KiB)', [2.444, 2.368], 4096],
      ['push_u64_le_4k', '512 x push_u64_le (4 KiB)', [2.56, 2.411], 4096],
      [
        'push_bytes_64k',
        '16 x 4 KiB push_bytes (64 KiB)',
        [0.953, 1.033],
        65536
      ],
      [
        'frame_mux_4k',
        'RIFF header + 16 chunks + patch_u32',
        [0.347, 0.405],
        4188
      ],
      ['push_utf8_4k', '4096 ASCII push_utf8 (4 KiB)', [2.802, 15.337], 4096],
      ['find_byte_4k', 'ReadBuf::find_byte (4 KiB)', [1.642, 1.736], 4096],
      ['find_crlf_4k', 'ReadBuf::find_crlf (4 KiB)', [1.686, 1.763], 4096]
    ]
  ]
]
