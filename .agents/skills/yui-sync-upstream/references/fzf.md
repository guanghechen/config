# fzf

## 镜像取材

- 仓库：[guanghechen/mirror](https://github.com/guanghechen/mirror.git)。
- 预期 ref：`refs/heads/nvim@fzf`；2026-12-17 远端查询未找到，尚待建立或确认映射。
- 分支可用前仅保留本地来源盘点。以下同步步骤以确认镜像分支为前提，不从原始项目补取材料。

## 来源与本地范围

- 原始项目（仅归属说明）：`junegunn/fzf`，匹配与打分在 `src/algo/algo.go`，扩展语法在 `src/pattern.go`，
  测试向量在 `src/algo/algo_test.go` 与 `src/pattern_test.go`。
- 本地：[rust/yoz/src/fuzzy/](../../../../rust/yoz/src/fuzzy/) 的 `algo.rs`（FuzzyMatchV1/V2 与 exact、prefix、suffix、equal）、
  `class.rs`（字符类、打分常量与 scheme bonus 表）、`pattern.rs`（扩展语法）、`matcher.rs`（`extendedMatch`）与
  `tests.rs`（fzf 自带的测试向量）；Lua 类型见 [fuzzy.lua](../../../../lua/__types__/yoz/fuzzy.lua)。
- 来源锚点：v0.74.5，见 `mod.rs` 与 `algo.rs` 的模块注释；许可见 [licenses/fzf.txt](../../../../licenses/fzf.txt)。
- 本地契约：[Yoz Fuzzy](../../../../spec/design/yoz/fuzzy.md)；消费者是 picker 与 Treeview label 过滤。

## 如何更新

1. 固定目标版本，从 v0.74.5 比较 `algo.go`、`pattern.go` 及两份测试。
2. 打分、bonus、tiebreak 与语法的改动移植到对应 Rust 模块；上游新增或修改的测试向量同步到 `tests.rs`。
3. 保留 Yoz Fuzzy 契约中的本地约定，不引入 fzf 的进程、UI 或配置层。
4. 用目标版本的 fzf 运行结果顺序对照（见下），记录目标版本、采纳范围与验证，保留 MIT attribution，
   并同步源码注释和契约中的版本。

## 验证

```sh
cargo test --manifest-path rust/Cargo.toml -p yoz fuzzy::
node script/build.mjs
nvim -l __test__/run.lua __test__/specs/yoz/fuzzy_spec.lua
```

与 fzf 本身的结果顺序对照是显式运行的 ignored test，需要 `PATH` 上的 fzf 与测评语料，命令见
[perf_tests.rs](../../../../rust/yoz/src/fuzzy/perf_tests.rs) 中 `t_fzf_parity` 的说明；性能变化用 `node script/benchmark/fuzzy.mjs` 复测。

## 最近检查（2026-12-17）

- 远端 refs 查询未找到 `refs/heads/nvim@fzf`，没有可固定的同步目标。
- 本次只建立来源盘点，未改动代码。
