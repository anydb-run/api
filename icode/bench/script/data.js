// Verified post-optimization benchmark data from `moon run --release --target native/wasm-gc icode/bench`
export const LIB_ICO = 0,
  LIB_PB = 1,
  LIB_JS = 2,
  HOST_NAME = 0,
  HOST_ARCH = 1,
  HOST_ROWS = 2,
  ROW_ID = 0,
  ROW_NOTE = 1,
  ROW_SER = 2,
  ROW_DE = 3,
  SZ_ID = 0,
  SZ_NOTE = 1,
  SZ_FNV64 = 2,
  SZ_BYTES = 3,
  // Each row: [id, note, [icode_ser_us, protobuf_ser_us, json_ser_us], [icode_de_us, protobuf_de_us, json_de_us]]
  HOST_LI = [
    [
      'Native',
      'Apple M2 Max · aarch64 · SIMD',
      [
        [
          'log',
          '10k structured log records',
          [427.1, 17756.63, 9454.61],
          [544.78, 5340.9, 12206.14]
        ],
        [
          'mesh',
          '25k 3D triangles (12x f32)',
          [1335.08, 25751.56, 57365.75],
          [1214.83, 12476.82, 50066.04]
        ],
        [
          'minecraft_savedata',
          '500 nested player structs',
          [337.92, 15424.38, 10289.35],
          [514.05, 5293.66, 12573.76]
        ],
        [
          'mk48',
          '1k updates & entity contacts',
          [1522.61, 38190.33, 63104.96],
          [3214.58, 19339.38, 71856.04]
        ]
      ]
    ],
    [
      'Wasm-GC',
      'moonrun · release',
      [
        [
          'log',
          '10k structured log records',
          [1484.87, 15661.31, 12418.42],
          [1039.11, 9207.39, 15510.31]
        ],
        [
          'mesh',
          '25k 3D triangles (12x f32)',
          [2887.99, 18413.15, 83896.92],
          [1814.75, 25044.54, 83655.81]
        ],
        [
          'minecraft_savedata',
          '500 nested player structs',
          [1111.49, 12317.67, 12348.29],
          [499.8, 9875.9, 17389.85]
        ],
        [
          'mk48',
          '1k updates & entity contacts',
          [3946.99, 32094.46, 115564.35],
          [3234.92, 38721.9, 126944.9]
        ]
      ]
    ]
  ],
  // Each row: [id, note, fnv64, [icode_bytes, protobuf_bytes, json_bytes]]
  SIZE_LI = [
    [
      'log',
      '10k structured log records',
      '4656c3b0436bcfb2',
      [359805, 885615, 1848610]
    ],
    [
      'mesh',
      '25k 3D triangles (12x f32)',
      'cdc60e698f493558',
      [1050106, 1750000, 7830055]
    ],
    [
      'minecraft_savedata',
      '500 nested player structs',
      'ccb4ad8c8fd59e6a',
      [172086, 613568, 1718034]
    ],
    [
      'mk48',
      '1k updates & entity contacts',
      '379d8bf345a2631c',
      [876601, 1833590, 9660865]
    ]
  ]
