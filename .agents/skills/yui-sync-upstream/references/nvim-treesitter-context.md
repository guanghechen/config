# nvim-treesitter-context

## 镜像取材

- 分支：[nvim@nvim-treesitter-context](https://github.com/guanghechen/mirror/tree/nvim%40nvim-treesitter-context)。
- 完整 ref：`refs/heads/nvim@nvim-treesitter-context`；2026-12-17 已确认远端存在，使用前重新解析固定 SHA。
- 本文的上游代码、文档和测试均从该镜像分支取材，文件路径相对分支根目录。

## 来源与本地范围

- 原始项目（仅归属说明）：`nvim-treesitter/nvim-treesitter-context`，数据在 `queries/*/context.scm`，运行时在 `lua/treesitter-context/`。
- 数据：`queries/*/context.scm`（26 种语言，`cpp` 继承 `c`），本地消费者是
  [query.lua](../../../../lua/era/dressing/treesitter_context/query.lua)。来源锚点 `67f432e59ebddc2a65535b81750cb68e73d11e01`，
  见各文件首行；许可见 [licenses/nvim-treesitter-context.txt](../../../../licenses/nvim-treesitter-context.txt)。
  首行是本地来源注释，与上游逐字比较时跳过。
- 运行时：[lua/era/dressing/treesitter_context/](../../../../lua/era/dressing/treesitter_context/) 替代该插件，按行为对照维护，
  不是逐文件移植。它沿用插件原先的 `mode = "cursor"`、`max_lines = "20%"` 与 `min_window_height = 30`；
  与上游的差异以 [Treesitter Context](../../../../spec/design/feat/treesitter-context.md) 为准。

## 如何更新

1. 从来源锚点（之后为最近已审查 revision）比较到目标 SHA 的 `queries/`，跳过各文件首行；新增语言只在有对应 parser 时加入。
2. 合并 query 差异时保留首行来源注释与 `; inherits:` 依赖；两者都要留在文件开头的注释块里，modeline 才会被识别。
3. 上游运行时的修复按行为对照：先用最小输入在本地复现，再按 query、layout、render 与 init 的分层修改；
   保留契约中的逐行 float、gutter 求值、事件调度与 scroll 动画配合，不引入插件的配置层。
4. 记录采纳的差异与目标 SHA，并更新 query 首行的 revision。

## 验证

```sh
nvim -l __test__/run.lua era/dressing/treesitter_context/
```

query 变更另用真实 parser 编译 `vim.treesitter.query.get(lang, "context")`，缺少 parser 的语言记录为验证缺口。

## 最近检查（2026-12-17）

- `nvim@nvim-treesitter-context` 的 tip 为 `020b45f4e7`，相对来源锚点 `67f432e` 只多出这一个 commit：render 复制
  extmark 时排除 `nvim.multicursor` 命名空间。本地 render 只写自己 namespace 的 extmark，不复制源 buffer 的 extmark，
  不适用。26 份 query 没有需要核对的增量。
- 本地运行时替代插件后，已在真实会话中逐一核对 26 种语言的 context；glsl 只取函数，与 `67f432e` 的上游 query 一致。
