import yargs from 'yargs'
import { PUBLISH_TIMEOUT_SEC } from './pub/pubConst.js'
import { BUMP_MODE_MAP, BUMP_PATCH } from './semver/bumpConst.js'

const argParse = async (arg_li = process.argv.slice(2)) => {
  const argv = await yargs(arg_li)
      .scriptName('dist.js')
      .usage(
        '用法: $0 [选项] [模块或路径...]\n\n按依赖拓扑自动发布 MoonBit 工作区中有改动的模块到 mooncakes.io。\n指定模块名或路径时，仅发布这些模块及其有改动的上游本地依赖。'
      )
      .example('$0 --dry-run', '预览发布计划')
      .example('$0 icode ./buf', '发布 icode、buf 及其有改动的上游本地依赖')
      .option('dry-run', {
        alias: 'n',
        type: 'boolean',
        default: false,
        describe: '仅预览发布计划，不修改与发布'
      })
      .option('bump', {
        alias: 'b',
        type: 'string',
        default: 'patch',
        choices: ['patch', 'minor', 'major'],
        describe: '代码修改时版本递增级别: patch, minor, major'
      })
      .option('timeout', {
        alias: 't',
        type: 'number',
        default: 48,
        describe: '发布超时时间（小时），默认 48'
      })
      .option('test', {
        type: 'boolean',
        default: true,
        describe: '是否在发布前执行单元测试'
      })
      .option('force', {
        alias: 'f',
        type: 'boolean',
        default: false,
        describe: '强制发布目标模块（未指定时为所有可发布模块）'
      })
      .help('h')
      .alias('h', 'help')
      .describe('h', '显示帮助信息')
      .version(false)
      .locale('zh_CN')
      .parseAsync(),
    raw_timeout = Number(argv.timeout),
    timeout_sec =
      Number.isFinite(raw_timeout) && raw_timeout >= 0
        ? Math.round(raw_timeout * 3600)
        : PUBLISH_TIMEOUT_SEC

  return {
    cwd: process.cwd(),
    is_dry_run: Boolean(argv.dryRun),
    is_force: Boolean(argv.force),
    no_test: !argv.test,
    bump_mode: BUMP_MODE_MAP[argv.bump] ?? BUMP_PATCH,
    specific_pkg_li: (argv._ || []).map(String),
    timeout_sec
  }
}

export default argParse
