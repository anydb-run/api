请按以下流程，创建项目文档

中文文档写入对应包目录的 `i18n/zh/README.md`。文档仓库独立于代码仓库，由 `init.sh` 浅克隆到 `doc/`，包目录的 `i18n` 软链接指向 `doc/<包路径>/i18n`。

英文由翻译工具生成，不要直接修改（除非是修订译文错误）。

中文标题不要写英文备注，可以用中文的地方，避免用英文。

不写许可证、版本、构建状态等信息，在 `README.mdt` 开头用 svg 徽章表达。

徽章放第一行、语言导航之前。多个徽章用空格分隔，写法为 `[![说明](图片地址)](跳转地址)`。

`README.mdt` 默认导入英文：末尾使用 `${ ./i18n/en/README.md }`。语言导航链接统一指向文档仓库 `anydb/api.doc` 中对应语言和包路径的 `README.md`。

一键修复：运行 `bun i` 安装依赖后，执行 `bun ./tool/readme.js` 会自动补全徽章行与多语言导航链接，并把 include 统一为英文。

默认徽章：

- AtomGit：`[![AtomGit](https://img.shields.io/badge/AtomGit-anydb%2Fapi-orange.svg)](https://atomgit.com/anydb/api)`
- GitHub：`[![GitHub](https://img.shields.io/badge/GitHub-anydb--run%2Fapi-181717.svg?logo=github)](https://github.com/anydb-run/api)`
- 许可证：`[![license](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](https://www.apache.org/licenses/LICENSE-2.0)`

子包徽章链接追加对应目录路径，例如 `https://atomgit.com/anydb/api/tree/main/foo`。

按需追加自定义徽章，`bun ./tool/readme.js` 会保留非默认徽章。

文档信息要简洁，不给重复信息。同样的话，不写两遍。

要炼字，用最少的文本，精准传递表达信息（而不是重复写 AI 味道的车轱辘话）。但也忌讳过于精简，导致难以理解。信息要完整，表达要流畅。

从产品经理的角度思考，如何向用户介绍它，解决了什么问题。标题下面，先用几行文字，快速概述。

多换行，降低阅读压力。

用词要克制，避免使用形容词。禁止加粗，禁止使用表格，并列信息改用无序列表；不写具体数量（如表数、函数数、包数），避免文档与代码脱节。

## 多语言文档的 include 规范

`README.mdt` 与 `i18n/zh/README.md` 中用 `${ ... }` 引用的文件，路径不能含 `zh` 或任何具体语言标记，否则翻译工具生成其他语言版本时，引用的依然是中文版片段。

正确做法：

- 把被引用的片段放在包自己的 `i18n/zh/` 目录下（与 `README.md` 同级）
- 引用时用相对路径 `${ ./片段名.md }`，不带任何语言目录
- 翻译工具会基于 `i18n/zh/片段名.md` 自动生成 `i18n/<lang>/片段名.md`
- mdt 在生成 `i18n/<lang>/README.md` 时，`${ ./片段名.md }` 解析到对应语言的片段

反例（错误）：

```
${ ../../shared/i18n/zh/片段.md }     ← 路径含 zh，跨包
```

正例（正确）：

```
${ ./片段.md }     ← 包自己的 i18n/zh/README.md 引用 i18n/zh/片段.md
```

## 库文档写法

如果是库，不写安装章节，直接写使用与接口。在 `examples` 或测试中创建使用演示，文档给出使用演示的代码。如函数多，每个函数一个三级小章节。如函数少，一个加注释代码块即可。要保证文档和示例的代码逻辑一致，文档中演示代码的注释要和文档语言一致（如：中文文档中用中文注释）。

依赖声明只在命令行工具或需要宿主包管理的绑定时出现；其他库不重复写版本号。

包暴露的接口，要极简主义，清理不必要的 `pub`。

介绍依赖、相关库，用绝对链接，不用相对链接。

## 文档生成流程

写完后汇报工作小结，让用户审查，审批后，再：

1. 运行 `bun ./tool/readme.js` 修复 `README.mdt` 的徽章与语言链接
2. 运行 `bun x mdt` 从 `README.mdt` 生成 `README.md`
3. 运行 i18n-site 生成其他语言的翻译
4. 运行 `moon check` 与 `moon test` 验证代码和文档示例
