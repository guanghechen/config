# blink.pairs

## 镜像取材

- 分支：[nvim@blink.pairs](https://github.com/guanghechen/mirror/tree/nvim%40blink.pairs)。
- 完整 ref：`refs/heads/nvim@blink.pairs`；2026-12-17 已确认远端存在，使用前重新解析固定 SHA。
- 本文的上游代码、文档和测试均从该镜像分支取材，文件路径相对分支根目录。

## 来源与本地范围

- 原始项目（仅归属说明）：`saghen/blink.pairs`。键入侧对应 `lua/blink/pairs/` 的 `rule.lua`、`mappings` 与 `context`；
  原生侧对应 `src/parser/`（切分器与 `languages`）及 `matcher/src` 的 `define_matcher!`。
- 本地：
  - 键入规则与动作：[lua/era/keystroke/pairs/](../../../../lua/era/keystroke/pairs/) 的 `rule.lua`、`ops.lua`、`context.lua`；
    `init.lua` 是本地入口。
  - 切分与配对：[rust/yoz/src/pairs/](../../../../rust/yoz/src/pairs/) 的 `scan.rs`、`matching.rs`、`language.rs` 与 `document.rs`。
  - 数据：`queries/*/pairs_*.scm`（rust、latex、typst 共 6 个）。
- 来源锚点：v0.5.0（`4e43012356d33a26f69eae475f746fbe9f325f44`），见上述源码注释与 [Yoz Pairs](../../../../spec/design/yoz/pairs.md)；
  许可见 [licenses/blink.pairs.txt](../../../../licenses/blink.pairs.txt)。
- 本地契约：[Pairs](../../../../spec/design/feat/pairs.md) 与 [Yoz Pairs](../../../../spec/design/yoz/pairs.md)，两者列出与 blink.pairs 的全部差异。
- 对照数据：由 blink.pairs 实际运行生成，键入的 `blink.json` 供 `typing_spec` 比较，切分与配对的
  [blink.txt](../../../../__test__/fixtures/pairs/blink.txt) 供 `rust/yoz/src/pairs/tests.rs` 比较，生成脚本见
  [键入](../../../../__test__/specs/era/keystroke/pairs/_fixtures/generate.lua) 与 [切分与配对](../../../../__test__/specs/yoz/_fixtures/pairs/generate.lua)。

## 如何更新

1. 固定目标 SHA，从来源锚点比较：键入侧看默认规则、`mappings` 动作与 `context`；原生侧看切分器状态机、
   `calculate_stack_heights`、`match_pair` 与 `define_matcher!` 的语言定义。
2. 规则与动作的修复移植到对应 Lua 文件；切分、配对与语言定义的修复移植到 `rust/yoz/src/pairs/` 的对应模块，
   保持纯 Rust、不依赖 Neovim、不引入外部依赖。
3. 保留两份契约列出的差异：raw string 与缩进修正的上限、不使用 nightly SIMD 切分器、文档随行编辑增量重新切分，
   以及只适配本配置、不提供配置项。
4. 在目标版本的 blink.pairs 上用两个 `generate.lua` 重新生成对照数据，按差异逐项判断移植或记录保留；
   记录目标 SHA、采纳范围与验证，保留 MIT attribution，并同步源码注释和契约中的版本。

## 验证

```sh
cargo test --manifest-path rust/Cargo.toml -p yoz pairs::
node script/build.mjs
nvim -l __test__/run.lua era/keystroke/pairs/
nvim -l __test__/run.lua __test__/specs/yoz/pairs_spec.lua
nvim -l __test__/run.lua __test__/specs/era/m/pairs_spec.lua
nvim -l __test__/run.lua __test__/specs/era/dressing/pairs_spec.lua
```

原生 spec 加载 `node script/build.mjs` 安装的库，Rust 改动后先重新构建。性能变化见 [Pairs 测评](../../../../__test__/bench/pairs/README.md)。

## 最近检查（2026-12-17）

- `nvim@blink.pairs` 的 tip 就是来源锚点 `4e43012`，没有需要核对的增量。
- 本次只建立来源盘点，未改动代码或对照数据。
