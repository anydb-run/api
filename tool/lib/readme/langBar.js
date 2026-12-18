import { CODE } from '@i18n.site/lang/CODE.js'
import NAME from '@i18n.site/lang/NAME.js'

const OWNER = 'anydb',
  DOC_REPO = 'api.doc',
  BRANCH = 'main',
  HOST = 'atomgit.com',
  SVG_PREFIX = 'https://fastly.jsdelivr.net/npm/@i18n.site/svg@2.2.2/',
  langBar = (rel_dir) => {
    const prefix = rel_dir ? rel_dir + '/' : ''
    return CODE.map(
      (code, idx) =>
        '[![' +
        NAME[idx] +
        '](' +
        SVG_PREFIX +
        code +
        '.svg)](https://' +
        HOST +
        '/' +
        OWNER +
        '/' +
        DOC_REPO +
        '/blob/' +
        BRANCH +
        '/' +
        prefix +
        'i18n/' +
        code +
        '/README.md)'
    ).join(' ')
  }

export default langBar
