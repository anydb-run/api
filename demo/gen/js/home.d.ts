// DON'T EDIT , GEN BY hix/gen

import type { ReqOptLi } from './hix/_.js'

/** Query PostgreSQL and Valkey versions concurrently, returning `(pg_state, pg_ver, vk_state, vk_ver)`. */
export function versions(timeout_ms: number, opt_li?: ReqOptLi): Promise<[number, string, number, string]>

