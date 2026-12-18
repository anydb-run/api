// DON'T EDIT , GEN BY hix/gen

/** Business errors of the `demo` module. */

import type { ReqOptLi } from './hix/_.js'

/** Business errors of the `demo` module. */
export type DemoErr = 0 | 1
/** Input string was empty after trimming. */
export declare const DEMO_ERR_EMPTY_TITLE: 0
/** Requested item was not found. */
export declare const DEMO_ERR_NOT_FOUND: 1

/** Report the device cookie base64 id and resolved client IP. */
export function who(opt_li?: ReqOptLi): Promise<[string, string]>

/** Echo `msg` and the sum of `nums`. */
export function echo(msg: string, nums: Array<number>, opt_li?: ReqOptLi): Promise<[string, number]>

/** Store a session cookie in the response head and greet `name`. */
export function login(name: string, opt_li?: ReqOptLi): Promise<string>

/** Stream `steps` counter values, sleeping `ms` between items. */
export function progress(steps: number, ms: number, opt_li?: ReqOptLi): AsyncGenerator<number, void, unknown>

/** Extract authenticated user id (fails with `NeedSignin` when guest). */
export function userInfo(opt_li?: ReqOptLi): Promise<number>

/** Extract optional guest user id (`0` when unauthenticated). */
export function guestInfo(opt_li?: ReqOptLi): Promise<number>

/** Validate `title`, raising `DemoErr` on invalid inputs. */
export function checkTitle(title: string, opt_li?: ReqOptLi): Promise<string>

/** Perform a captcha-protected action. */
export function secretAction(tag: string, opt_li?: ReqOptLi): Promise<string>

/** Return how many times `CookieI`'s UID resolver ran in this HTTP batch. */
export function uidLookupCount(opt_li?: ReqOptLi): Promise<number>

