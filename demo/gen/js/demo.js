// DON'T EDIT , GEN BY hix/gen

/** Business errors of the `demo` module. */

import { req, reqCap, stream } from './hix/_.js'
import { enu, str, u32, u64, struct } from '@i18n.site/icode/decode.js'
import { str as strE, u32 as u32E, vec as vecE, struct as structE } from '@i18n.site/icode/encode.js'

const
  DemoErrD = /*#__PURE__*/ enu(2),
  _0 = /*#__PURE__*/ struct([
    /* 0 */ str,
    /* 1 */ str
  ]),
  _1 = /*#__PURE__*/ struct([
    /* 0 */ str,
    /* 1 */ u32
  ]),
  _2 = /*#__PURE__*/ vecE(u32E),
  _3 = /*#__PURE__*/ structE([
    /* 0 msg */ strE,
    /* 1 nums */ _2
  ]),
  _4 = /*#__PURE__*/ structE([
    /* 0 name */ strE
  ]),
  _5 = /*#__PURE__*/ structE([
    /* 0 steps */ u32E,
    /* 1 ms */ u32E
  ]),
  _6 = /*#__PURE__*/ structE([
    /* 0 title */ strE
  ]),
  _7 = /*#__PURE__*/ structE([
    /* 0 tag */ strE
  ])

export const
  /** Input string was empty after trimming. */
  DEMO_ERR_EMPTY_TITLE = 0,
  /** Requested item was not found. */
  DEMO_ERR_NOT_FOUND = 1,
  /** Report the device cookie base64 id and resolved client IP. */
  who = /*#__PURE__*/ req.bind(0, 'demo/who', 0, _0, 0),
  /** Echo `msg` and the sum of `nums`. */
  echo = (msg, nums, opt_li) => req('demo/echo', _3([msg, nums]), _1, 0, opt_li),
  /** Store a session cookie in the response head and greet `name`. */
  login = (name, opt_li) => req('demo/login', _4([name]), str, 0, opt_li),
  /** Stream `steps` counter values, sleeping `ms` between items. */
  progress = (steps, ms, opt_li) => stream('demo/progress', _5([steps, ms]), u32, 0, opt_li),
  /** Extract authenticated user id (fails with `NeedSignin` when guest). */
  userInfo = /*#__PURE__*/ req.bind(0, 'demo/user_info', 0, u64, 0),
  /** Extract optional guest user id (`0` when unauthenticated). */
  guestInfo = /*#__PURE__*/ req.bind(0, 'demo/guest_info', 0, u64, 0),
  /** Validate `title`, raising `DemoErr` on invalid inputs. */
  checkTitle = (title, opt_li) => req('demo/check_title', _6([title]), str, DemoErrD, opt_li),
  /** Perform a captcha-protected action. */
  secretAction = (tag, opt_li) => reqCap('demo/secret_action', _7([tag]), str, DemoErrD, opt_li),
  /** Return how many times `CookieI`'s UID resolver ran in this HTTP batch. */
  uidLookupCount = /*#__PURE__*/ req.bind(0, 'demo/uid_lookup_count', 0, u32, 0)
