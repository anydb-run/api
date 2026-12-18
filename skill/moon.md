# MoonBit AI 开发流程与代码质量指南

本文档定义本仓库的 MoonBit AI 辅助开发流程、脚本工具分工、静态检查规范与性能优化要点。

## 1. 端到端 AI 开发流程

1. 确认工具链与新建包
   - 查看根目录 `moon.mod` 与目标包 `moon.pkg`，用 `moon version --all` 核对编译器版本
   - 新建 MoonBit 包统一执行 `./new.js <包名>`（可执行包加 `--bin`），禁止手写脚手架

2. 语义探索优先于全文搜索
   - 先用 `moon ide doc` 查询标准库与依赖签名，避免凭记忆猜测方法名或模块路径
   - 用 `moon ide outline`、`moon ide peek-def`、`moon ide find-references`、`moon ide workspace-symbols` 精准定位定义与调用点，按行范围读取实现
   - 文本级搜索执行 `./search.sh <关键字>`

3. 契约先行
   - 新建包或大改接口时，先用 `declare pub type` 与 `declare pub fn` 固定最小公开契约
   - 先编写黑盒测试 `*_test.mbt` 或文档 `mbt check` 示例，再填充实现

4. 小步实现与日常检查闭环
   - 每次只围绕一个主题修改，不把行为改动与纯重构混在同一次编辑中
   - 每次编辑后执行一键格式化、多目标检查与测试：

     ```bash
     ./tool/check.js <包名>
     ```

5. 覆盖率、严格 Lint 与接口收敛
   - 覆盖率补测：`./tool/cov.js <包名或文件>`
   - 严格静态审查（Clippy 级）：`./tool/lint.js <包名>`（带自动修复加 `--fix`）
   - 提交前全量门禁（格式化、更新 `.mbti`、双目标检查与测试、导出审计）：`./tool/verify.js [包名]`

6. 产物构建与文档同步
   - 构建产物使用根目录脚本：`./native.debug.js <包名>`、`./native.release.js <包名>`、`./wasm.gc.debug.js <包名>`、`./wasm.gc.release.js <包名>`
   - 包文档与多语言 README 按 `skill/doc.md` 流程生成

## 2. 类似 Rust Clippy 的静态检查体系

MoonBit 没有独立的 `moon lint` 子命令。对应 Rust Clippy 的静态分析、风格检查、冗余诊断与自动修复能力内置在编译器与工具链中，仓库已将其封装为 `./tool/lint.js <包名>`（支持 `--fix`）：

- 默认检查（已内置于 `./tool/check.js` 与 `./tool/verify.js`）：`moon check --deny-warn`，涵盖 `syntax_lint`、`unused_mut`、`unused_value`、`partial_match`、`guard_inexhaustive`、`guard_redundant_*`、`fragile_catch_all`、`unused_try`、`unused_error_type`、`result_error_return`、`cancellable_defer`、`ambiguous_precedence`、`method_shadowing` 等近百条内置规则
- 严格扩展规则（对应 `clippy::pedantic`，已内置于 `./tool/lint.js`）：`+prefer_readonly_array`、`+prefer_fixed_array`、`+unnecessary_annotation`、`+unnecessary_view_op`、`+ambiguous_range_direction`、`+missing_doc`、`+unsafe_operation`、`moon fix`（加 `--fix`）以及 `moon ide analyze` 冗余 `pub` 导出审计
- 规则解释与形式化证明：用 `moon explain --diagnostic [编号或名称]` 与 `moon explain --attribute [名称]` 查看诊断说明，关键不变量使用 `moon prove` 验证

### 2.1 警告抑制原则

- 禁止在 `moon.pkg` 中全局关闭宽泛警告编号（例如 `-14` 会静默所有 `alert` 提示，掩盖实验性或废弃接口风险）
- 确需豁免时用属性精确标注到单个函数或声明，例如 `#warnings("-alert_experimental")` 或 `#warnings("-unused_error_type")`

## 3. 语义导航与安全重构

- 查标准库、第三方包或当前包 API：`moon ide doc "<查询>"`
- 通读大文件前先看顶层结构：`moon ide outline <目录或文件>`
- 定位符号定义（支持 `-loc path:line:col`）：`moon ide peek-def <符号>`
- 跨包查找所有调用点：`moon ide find-references <符号>`
- 查看推导类型与文档：`moon ide hover <符号>`
- 安全重命名符号：先运行 `moon ide rename <旧名> <新名>` 预览，确认后追加 `--apply`
- 审计并收敛冗余 `pub` 导出：`moon ide analyze [路径]`

重构节奏约定：

- 先改包边界与可见性，再改局部语法与实现细节
- 自由函数改为类型方法时，用 `#as_free_fn(旧名, deprecated="...")` 保留平滑过渡，根据警告逐步迁移调用点
- 跨包迁移公开符号时，先在原包保留 `pub using @目标包 { 符号 }`，用 `moon ide find-references` 迁完调用方后再删除转发

## 4. 编码与架构规范

- 块级组织：顶层定义之间统一用 `///|` 分隔；同包内文件不构成命名空间，按单一职责拆分为短文件，废弃实现集中放到 `deprecated.mbt`
- 公开接口极简：辅助函数去掉 `pub`，内部共享逻辑放入 `internal/` 包，跨包调用尽量显式限定 `@pkg.fn`
- 声明式写法：优先对数组、字符串、字节切片做模式匹配（`ArrayView`、`StringView`、`BytesView`）并配合 `is` 守卫；简单下标遍历用 `for i in 0..<n` 或 `for i, x in xs`，带状态迭代优先函数式 `for ... continue ... nobreak`
- 现代语法：trait 派生统一使用 `#derive(Eq, Debug)`，不用旧写法 `derive(...)`；错误处理使用 `suberror`、`raise` 与 `try ... catch ... noraise`
- 多目标与 SIMD 隔离：涉及宿主 I/O 的包在 `moon.pkg` 中配置 `supported_targets`（如 `"native+wasm"`）；同时支持线性内存与 `wasm-gc` 的底层包应拆文件，并用条件导入与 `#cfg(any(target="native", target="wasm"))` / `#cfg(not(any(target="native", target="wasm")))` 分别实现 SIMD 与标量/SWAR 路径
- 自动化脚本：MoonBit 侧独立脚本优先写为 `.mbtx`（用 `moonx` 运行）；仓库通用工程操作优先封装并调用 `./tool/` 脚本

## 5. 测试、基准评测与性能分析

- 测试分层：公开行为写在 `*_test.mbt`（显式使用 `@pkg` 前缀，不依赖 `test_unqualified_package`）或文档 `mbt check` 示例中；仅涉及包内私有逻辑或可执行包基准测试时使用 `*_wbtest.mbt`（注意包目录 basename 为 `bench` 时，给 `moonbitlang/core/bench` 起别名 `@mbench` 以避开黑盒冲突）
- 断言与快照：确定性结果优先用 `assert_eq` 或 `assert_true(x is Pattern(...))`；结构化调试快照用 `#derive(Debug)` 配合 `debug_inspect`，不为了测试快照专门派生 `Show`；仅在预期输出有意变化时执行 `moon test --update`
- 常用性能与覆盖率脚本：
  - 测试覆盖率：`./tool/cov.js <包名或文件>`
  - Release 基准评测：`./tool/bench.js <包名>`（可选 `-t native|wasm-gc`）
  - Native 热点采样剖析：`./tool/prof.js <可执行包名>`（输出 `_build/native/release/profile/.../profile.json`）
  - Wasm-GC WAT 检查：`./tool/wat.js <可执行包名> [函数正则]`
- Native 与 Wasm-GC 常见优化手段：
  - 小巧高频编解码/缓冲读写函数标为 `#inline`，容量扩容冷路径拆成 `#inline(never)` 辅助函数（如 `reserve` 内联检查 + `reserve_grow` 冷扩容），避免慢路径阻碍内联
  - 确定不含引用环的纯数据/缓冲结构体标注 `#unsafe_cycle_free`，降低 Native 引用计数运行时的环检测开销（含外部闭包的泛型封装禁用此标记）
  - 把 `planes[k].data`、`col.data`、`col.off` 等数组/结构体字段与偏移量提到紧循环外局部绑定，在 Wasm-GC 中消除迭代内边界检查与多层解引用
  - 批量写入前一次性 `reserve` 所需字节数并用 `unsafe_write_uint*_le` / 视图切片直写，替代逐元素 `push` 与临时缓冲区二次拷贝
  - 对纯 ASCII 探测等路径采用单遍投机写入（边扫描累加掩码，确认合法后提交长度），避免对同批字符串或字节切片反复双遍扫描
  - 使用 `FixedArray[T]` 与 `BytesView` / `ArrayView` 避免中间副本与装箱分配；构建发布产物用 `./wasm.gc.release.js <包名>` 触发 `wasm-opt` 压缩体积

## 6. 提交前自检清单

提交代码前运行全量门禁，并按提示核对 `git diff -- '*.mbti'` 确认对外接口符合预期：

```bash
./tool/verify.js [包名...]
```
