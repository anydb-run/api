import {
  ERR_FATAL,
  ERR_RATE_LIMIT,
  ERR_RETRY,
  ERR_UNAUTHORIZED
} from './errConst.js'

const PUB_ERR_KEYWORD_MAP = [
    [
      ERR_UNAUTHORIZED,
      [
        'registry login is required',
        'run `moon login`',
        'not login',
        'not seem to be an owner',
        'not an owner',
        'status: 401',
        'status: 403',
        '401 unauthorized',
        '403 forbidden',
        'unauthorized',
        'permission denied',
        'access denied',
        'not authorized',
        'not permitted'
      ]
    ],
    [
      ERR_RATE_LIMIT,
      [
        'status: 429',
        'status 429',
        '429 too many requests',
        'too many requests',
        'rate limit',
        'rate-limit',
        'published too many',
        'throttled'
      ]
    ],
    [
      ERR_FATAL,
      [
        'moon check failed',
        'failed when checking project',
        'failed to parse manifest',
        'missing or empty',
        'invalid configuration',
        'status: 400',
        '400 bad request',
        'status: 413',
        'payload too large',
        'status: 422',
        'unprocessable'
      ]
    ]
  ],
  publishErrClassify = (output) => {
    const lower = output.toLowerCase()
    for (const [err_type, keyword_li] of PUB_ERR_KEYWORD_MAP) {
      for (const keyword of keyword_li) {
        if (lower.includes(keyword)) return err_type
      }
    }
    return ERR_RETRY
  }

export default publishErrClassify
