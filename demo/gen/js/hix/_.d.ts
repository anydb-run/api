import type { Decoder } from '@i18n.site/icode/decode.js'

export declare const EXTRA_CAPTCHA_ANSWER: 1

/** A unique nonzero byte tag and its binary payload. */
export type CallExtra = readonly [kind: number, data: Uint8Array]

/** Fetch-compatible transport function used for every RPC request. */
export type FetchFn = (
  input: string | URL | Request,
  init?: RequestInit
) => Promise<Response>

/** Submits captcha answer bytes on the RPC call; returns `true` when settled or a fresh challenge on retry. */
export type CaptchaSubmit = (
  captcha_answer: Uint8Array
) => Promise<Uint8Array | true>

/** Captcha solver receiving challenge bytes, optional abort signal, and direct RPC submit callback. */
export type CaptchaFn = (
  challenge: Uint8Array,
  signal: AbortSignal | undefined,
  submit: CaptchaSubmit
) => void | Promise<void>

/** Return a promise that settles when the sign-in UI closes. */
export type SigninFn = () => void | Promise<unknown>

/** Status listener receiving payload bytes and the constructed Error instance. */
export type StatusHook = (payload: Uint8Array, err: Error) => void

/** List of `[name, value]` request header pairs. */
export type HeaderPairLi = ReadonlyArray<readonly [string, string]>

/** Plain options object accepted by RPC calls. */
export type ReqOptLi = {
  base?: string
  signal?: AbortSignal
  headers?: HeadersInit
  extra_li?: ReadonlyArray<CallExtra>
}

/** Builder options independently for each request. */
export interface ReqOptions extends ReqOptLi {
  setBase(url: string): this
  setSignal(signal: AbortSignal): this
  setHeaders(headers: HeadersInit): this
  setExtras(extra_li: ReadonlyArray<CallExtra>): this
}
export declare function reqOptions(): ReqOptions

export declare const STATE_OK: 0
export declare const STATE_STREAM_ITEM: 1
export declare const STATE_STREAM_END: 2
export declare const STATE_ERR: 3
export declare const STATE_CAPTCHA: 10
export declare const STATE_NEED_SIGNIN: 11
export declare const STATE_NO_PERMISSION: 12
export declare const STATE_RATE_LIMIT: 13
export declare const STATE_TIMEOUT: 14
export declare const STATE_MISS_FUNC: 100
export declare const STATE_ARGS_INVALID: 101
export declare const STATE_BATCH_LIMIT: 102
export declare const STATE_INTERNAL: 103
export declare const STATE_MIDDLEWARE_ERR: 104

/** Framework status code matching `hix::State`. */
export type StatusCode =
  | typeof STATE_OK
  | typeof STATE_STREAM_ITEM
  | typeof STATE_STREAM_END
  | typeof STATE_ERR
  | typeof STATE_CAPTCHA
  | typeof STATE_NEED_SIGNIN
  | typeof STATE_NO_PERMISSION
  | typeof STATE_RATE_LIMIT
  | typeof STATE_TIMEOUT
  | typeof STATE_MISS_FUNC
  | typeof STATE_ARGS_INVALID
  | typeof STATE_BATCH_LIMIT
  | typeof STATE_INTERNAL
  | typeof STATE_MIDDLEWARE_ERR

/** Dispatches one unary RPC call, coalescing calls per microtask across modules. */
export declare function req(
  uri: string,
  arg_bin: Uint8Array | 0 | undefined,
  ok_dec: 0,
  err_dec: Decoder<unknown> | 0,
  options?: ReqOptLi
): Promise<void>
export declare function req<T>(
  uri: string,
  arg_bin: Uint8Array | 0 | undefined,
  ok_dec: Decoder<T>,
  err_dec: Decoder<unknown> | 0,
  options?: ReqOptLi
): Promise<T>
export declare function req<T>(
  uri: string,
  arg_bin: Uint8Array | 0 | undefined,
  ok_dec: Decoder<T> | 0,
  err_dec: Decoder<unknown> | 0,
  options?: ReqOptLi
): Promise<T | undefined>

/** Dispatches one unary RPC call with captcha handling (never batched). */
export declare const reqCap: typeof req

/** Starts one server-streaming RPC call and yields decoded items. */
export declare function stream(
  uri: string,
  arg_bin: Uint8Array | 0 | undefined,
  item_dec: 0,
  err_dec: Decoder<unknown> | 0,
  options?: ReqOptLi
): AsyncGenerator<void, void, unknown>
export declare function stream<T>(
  uri: string,
  arg_bin: Uint8Array | 0 | undefined,
  item_dec: Decoder<T>,
  err_dec: Decoder<unknown> | 0,
  options?: ReqOptLi
): AsyncGenerator<T, void, unknown>
export declare function stream<T>(
  uri: string,
  arg_bin: Uint8Array | 0 | undefined,
  item_dec: Decoder<T> | 0,
  err_dec: Decoder<unknown> | 0,
  options?: ReqOptLi
): AsyncGenerator<T | undefined, void, unknown>

/** Starts one server-streaming RPC call with captcha handling (never batched). */
export declare const streamCap: typeof stream

export declare function init(url: string): () => void
type Setter<T> = (value: T | null) => () => void
export declare const setFetch: Setter<FetchFn>
export declare const baseUrl: () => string
export declare const transport: () => FetchFn
export declare const net: FetchFn

export declare const DEFAULT_BATCH_LEN: 64
export declare const DEFAULT_BATCH_BYTE: 262144
export declare function setBatchLimit(
  value: number | null
): (() => void) | undefined
export declare const setBatchBytes: typeof setBatchLimit
export declare const setCaptcha: Setter<CaptchaFn>
export declare const setSignin: Setter<SigninFn>
export declare const setOnOk: Setter<StatusHook>
export declare const setOnStreamItem: Setter<StatusHook>
export declare const setOnStreamEnd: Setter<StatusHook>
export declare const setOnErr: Setter<StatusHook>
export declare const setOnCaptcha: Setter<StatusHook>
export declare const setOnNeedSignin: Setter<StatusHook>
export declare const setOnNoPermission: Setter<StatusHook>
export declare const setOnRateLimit: Setter<StatusHook>
export declare const setOnTimeout: Setter<StatusHook>
export declare const setOnMissFunc: Setter<StatusHook>
export declare const setOnArgsInvalid: Setter<StatusHook>
export declare const setOnBatchLimit: Setter<StatusHook>
export declare const setOnInternal: Setter<StatusHook>
export declare const setOnMiddlewareErr: Setter<StatusHook>

export declare const ERR_STATE: 0
export declare const ERR_PAYLOAD: 1

/** `[state, payload]` tuple associated with a framework status rejection. */
export type StatusErrData = readonly [state: StatusCode, payload: Uint8Array]

/** Reads `[state, payload]` from a framework status rejection, if present. */
export declare const statusOf: (err: unknown) => StatusErrData | undefined
