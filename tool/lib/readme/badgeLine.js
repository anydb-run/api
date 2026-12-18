import badgeLineIs from './badgeLineIs.js'

const OWNER = 'anydb',
  GITHUB_ORG = 'anydb-run',
  BRANCH = 'main',
  HOST = 'atomgit.com',
  LICENSE_BADGE =
    '[![license](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](https://www.apache.org/licenses/LICENSE-2.0)',
  badgeLine = (repo_name, rel_dir, first_line = '') => {
    const atomgit_href = rel_dir
        ? 'https://' +
          HOST +
          '/' +
          OWNER +
          '/' +
          repo_name +
          '/tree/' +
          BRANCH +
          '/' +
          rel_dir
        : 'https://' + HOST + '/' + OWNER + '/' + repo_name,
      atomgit_badge =
        '[![AtomGit](https://img.shields.io/badge/AtomGit-anydb%2F' +
        repo_name +
        '-orange.svg)](' +
        atomgit_href +
        ')',
      github_href = rel_dir
        ? 'https://github.com/' +
          GITHUB_ORG +
          '/' +
          repo_name +
          '/tree/' +
          BRANCH +
          '/' +
          rel_dir
        : 'https://github.com/' + GITHUB_ORG + '/' + repo_name,
      github_badge =
        '[![GitHub](https://img.shields.io/badge/GitHub-anydb--run%2F' +
        repo_name +
        '-181717.svg?logo=github)](' +
        github_href +
        ')'

    let extra = ''
    if (badgeLineIs(first_line)) {
      extra = first_line
        .trim()
        .split(/(?=\[!\[)/)
        .map((t) => t.trim())
        .filter(
          (t) =>
            t.length > 0 &&
            !t.includes('img.shields.io/badge/AtomGit-') &&
            !t.includes('img.shields.io/badge/GitHub-') &&
            !t.includes('img.shields.io/badge/license-')
        )
        .join(' ')
    }

    const badge_li = [atomgit_badge, github_badge]
    if (extra) badge_li.push(extra)
    badge_li.push(LICENSE_BADGE)
    return badge_li.join(' ')
  }

export default badgeLine
