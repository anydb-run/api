// DON'T EDIT , GEN BY hix/gen

import { req } from './hix/_.js'
import { u8, str, struct } from '@i18n.site/icode/decode.js'
import { u32 as u32E, struct as structE } from '@i18n.site/icode/encode.js'

const
  _0 = /*#__PURE__*/ struct([
    /* 0 */ u8,
    /* 1 */ str,
    /* 2 */ u8,
    /* 3 */ str
  ]),
  _1 = /*#__PURE__*/ structE([
    /* 0 timeout_ms */ u32E
  ])

export const
  /** Query PostgreSQL and Valkey versions concurrently, returning `(pg_state, pg_ver, vk_state, vk_ver)`. */
  versions = (timeout_ms, opt_li) => req('home/versions', _1([timeout_ms]), _0, 0, opt_li)
