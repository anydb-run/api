// Learn more about moon.mod configuration:
// https://docs.moonbitlang.com/en/latest/toolchain/moon/module.html
//
// To add a dependency, run this command in your terminal:
//   moon add moonbitlang/x
//
// Or manually declare it in `import`, for example:
// import {
//   "moonbitlang/x@0.4.6",
// }

name = "anydb/api"

version = "0.1.0"

readme = "README.mbt.md"

repository = ""

license = "Apache-2.0"

keywords = [ ]

preferred_target = "wasm"

description = ""

import {
  "anydb/icode@0.1.3",
  "moonbitlang/parser@0.4.10",
  "moonbitstack/moonimage@0.3.1",
  "WENwenZU/moon-webp@0.1.2",
  "mizchi/image@0.5.0",
}
