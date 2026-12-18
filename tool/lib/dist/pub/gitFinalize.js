import { $ } from 'bun'
import errExit from '../errExit.js'
import { ERR, blueLog, cyanLog, greenLog } from '../log.js'

const GIT_PUSH_TIMEOUT_MS = 180_000,
  gitCmdTimeout = (arg_li, cwd) =>
    Bun.spawn(['git', ...arg_li], {
      cwd,
      stdout: 'inherit',
      stderr: 'inherit',
      timeout: GIT_PUSH_TIMEOUT_MS
    }).exited,
  gitFinalize = async (root_dir, published_li) => {
    const published_summary = published_li
        .map((item) => item.name + '@' + item.version)
        .join(', '),
      git_status = (
        await $`git status --porcelain`.cwd(root_dir).quiet().text()
      ).trim()

    if (published_summary) {
      greenLog('\n发布成功列表: ' + published_summary)
    }

    if (git_status) {
      cyanLog('==> 提交版本与哈希更新...')
      const add_res = await $`git add --all`.cwd(root_dir).nothrow()
      if (add_res.exitCode !== 0) {
        errExit(`Git 暂存发布产物失败！(exit=${add_res.exitCode})`)
      }
      const diff_res = await $`git diff --cached --quiet`
        .cwd(root_dir)
        .quiet()
        .nothrow()
      if (diff_res.exitCode !== 0) {
        const msg = `chore(release): ${published_summary} [skip ci]`,
          commit_res = await $`git commit --no-verify -m ${msg}`
            .cwd(root_dir)
            .nothrow()
        if (commit_res.exitCode !== 0) {
          errExit(
            `Git 提交版本与 .dist.hash 失败！(exit=${commit_res.exitCode})`
          )
        }
      }
    }

    const ref_li = []
    for (const { name, version } of published_li) {
      const tag_name = `${name}-v${version}`,
        tag_res = await $`git tag -f ${tag_name}`.cwd(root_dir).nothrow()
      if (tag_res.exitCode !== 0) errExit('创建标签失败: ' + tag_name)
      ref_li.push('refs/tags/' + tag_name)
      blueLog('==> 已创建/更新标签: ' + tag_name)
    }

    cyanLog('==> 推送 Git 提交与标签...')
    const cur_branch =
        (
          await $`git branch --show-current`
            .cwd(root_dir)
            .quiet()
            .nothrow()
            .text()
        ).trim() || 'main',
      branch_code = await gitCmdTimeout(
        ['push', 'origin', 'HEAD:' + cur_branch],
        root_dir
      )

    if (branch_code !== 0) {
      ERR(`错误: Git 分支推送失败 (exit=${branch_code})！`)
      return false
    }
    if (ref_li.length > 0) {
      const tag_code = await gitCmdTimeout(
        ['push', 'origin', '--force', ...ref_li],
        root_dir
      )
      if (tag_code !== 0) {
        ERR(`错误: Git 标签推送失败 (exit=${tag_code})！`)
        return false
      }
    }
    return true
  }

export default gitFinalize
