# nvim-treesitter

## 镜像取材

- 分支：[nvim@nvim-treesitter](https://github.com/guanghechen/mirror/tree/nvim%40nvim-treesitter)。
- 完整 ref：`refs/heads/nvim@nvim-treesitter`；2026-12-17 已确认远端存在，使用前重新解析固定 SHA。
- 本文的上游代码、文档和测试均从该镜像分支取材，文件路径相对分支根目录。

## 来源与本地范围

- 原始项目（仅归属说明）：`nvim-treesitter/nvim-treesitter` 的 main 分支，queries 位于 `runtime/queries/`。
- 数据：[queries/lua/injections.scm](../../../../queries/lua/injections.scm) 是上游 `runtime/queries/lua/injections.scm`
  去掉 luadoc 注入的版本，原因见该文件开头的说明。来源锚点 `1a4f47b03dfe92d28de7d5654c67327ef008c9e6`
  （引入时锁定的插件版本），见文件首行；许可见 [licenses/nvim-treesitter.txt](../../../../licenses/nvim-treesitter.txt)。
- 适配层：[lua/era/plugin/nvim-treesitter.lua](../../../../lua/era/plugin/nvim-treesitter.lua)。它管理 parser 安装目录与预装列表，
  通过 mason 安装 `tree-sitter-cli`，调用 `setup` 与 `update`；启动时就把安装目录放上 runtimepath，并用
  `vim.treesitter.query.set` 设置上述 injections，因为插件的 queries 在 runtimepath 上先于本配置。
- 实际插件版本以 `lazy-lock.json` 为准。其他 query 组各有来源文档：[textobjects](nvim-treesitter-textobjects.md)、
  [context](nvim-treesitter-context.md)、[pairs](blink-pairs.md)，images 见 [snacks.nvim](snacks-nvim.md)。

## 如何更新

1. 固定目标 SHA。数据部分比较 `runtime/queries/lua/injections.scm` 从来源锚点到目标的变化，合并时继续去掉 luadoc 注入，
   保留文件开头的来源注释与说明。
2. 适配层核对 `setup` 选项（`install_dir`、folds、highlight、indent）、`update` 与安装接口，以及插件把 `install_dir`
   放上 runtimepath 的方式；本地在 `setup` 前移除自己预先加入的路径，避免重复。
3. 插件升级（更新 `lazy-lock.json`）与数据同步是不同的变更，分别说明影响；保留预装列表、mason 安装 CLI 的流程，
   以及安装目录在启动时进入 runtimepath 的时机。
4. 记录目标 SHA、采纳范围与验证，并更新数据文件首行的 revision。

## 验证

```sh
nvim -l __test__/run.lua __test__/specs/era/plugin/nvim-treesitter_spec.lua
```

injections 变更另用真实 lua parser 解析本地文件；去掉 luadoc 的依据是适配层中的测评注释，改动时在大 Lua 文件中复测滚动与输入。

## 最近核对（2026-12-17）

- 审查目标：`194492ac65136f5ad94e1815624cc8c2c59851c1`（`nvim@nvim-treesitter` 的 tip，也是 `846967f04` 升级后的锁定版本）。
- 基线与范围：只核对数据。来源锚点、升级前的锁定版本 `d3b7292` 与目标的 `runtime/queries/lua/injections.scm`
  内容相同，本地文件与它只差去掉的 luadoc 注入（6 行）。
- 结果：无需改动；适配层不在本次范围内。
- 验证：`nvim-treesitter_spec` 通过，`vim.treesitter.query.parse("lua", …)` 可解析本地文件；spec 运行时本机安装的插件仍是 `d3b7292`。
- 后续核对（本机插件升级到 `194492ac65` 后）：`a7250f678e` 把 go parser 改为维护中的 fork
  `stefanvanburen/tree-sitter-go`，`5cd21b8761` 升级了 latex parser；本机 parser-info 分别为 `228db229`、`1d822221`，
  与锁定 revision 一致。本地 `queries/go/` 的 2 份与 `queries/latex/` 的 4 份 query 均可解析；go 的 context 与
  textobjects query 在覆盖函数、方法、闭包、条件、循环、switch/select、类型与参数的样例上产出预期 capture。
