# gitsigns.nvim

## 镜像取材

- 分支：[nvim@gitsigns.nvim](https://github.com/guanghechen/mirror/tree/nvim%40gitsigns.nvim)。
- 完整 ref：`refs/heads/nvim@gitsigns.nvim`；2026-10-14 已确认远端存在，使用前重新解析固定 SHA。
- 本文的上游代码、文档和测试均从该镜像分支取材，文件路径相对分支根目录。

## 来源与本地范围

- 原始项目（仅归属说明）：`lewis6991/gitsigns.nvim`。
- 本地：[lua/era/m/git/](../../../../lua/era/m/git/)，涵盖 buffer/repo、hunk、diff、sign、blame、index、staging、watcher 等。
- 来源锚点：`bf77caa5da671f5bab16e4792711d5aa288e8db0`，见本地 `init.lua`。该总入口的历史注释不代表每个当前子模块都逐文件等同于该版本。
- 本地契约：[Git](../../../../spec/design/feat/git.md)。本地已形成独立的状态、jobs 与原生能力边界。

## 如何更新

1. 按问题定位上游 hunk/diff、buffer 更新、sign、blame 或 index 操作的改动，再映射到本地相应 owner。
2. 从最小 Git 场景验证是否适用：无 HEAD、untracked、删除行、部分暂存、外部 index 修改、编码或窗口关闭。
3. 保留本地 buffer/repository identity、异步任务取消、snapshot 新鲜度和 staging/reset 语义；后台读取与用户写操作的边界以本地契约为准。
4. 若差异涉及 native backend，沿调用链检查对应 Rust 实现；不把上游 Lua 后端整层覆盖到本地架构。
5. 记录已采纳的具体修复和本地等价实现，保留复制代码所需的许可与来源。

## 验证

```sh
nvim -l __test__/run.lua era/m/git/
```

按改动选择 hunk/sign/blame/status/index/staging 等 suite。使用测试拥有的隔离数据验证 Git 写入，不把用户当前工作区当操作 fixture。
涉及 Rust 时执行仓库 Rust checks；单项环境失败须注明触发步骤和未覆盖行为。

## 最近核对（2026-10-14）

- 审查目标：`fd780920613e541cbdfac41bf711583ed49f9249`（`nvim@gitsigns.nvim`）。
- 基线与范围：已核实来源锚点到目标的祖先关系并核对相关差异；范围按本地 Git 模块与现有 native backend 划分。
- 结果：已移植 watcher 失败 fallback：事件 watcher 创建/启动/回调失败后关闭旧 handles，异步轮询 HEAD/index/packed-refs/reftable/当前 ref，最多一轮 stat 在途；完整契约见现有 Git 设计。保留本地 native status/ignore/blame/staging、零计数 hunk 语义与 Diffview，不引入上游 CLI、diff panel 或 config runtime。完整许可见 [licenses/gitsigns.nvim.txt](../../../../licenses/gitsigns.nvim.txt)。
- 验证：`era/m/git/`：25 suites、204 cases 通过；包含 fs_event 启动及回调失败、ref 创建/切换、index 替换与 dispose 清理。

## 增量检查（2026-12-17）

- 范围：只核对 mirror 2026-12-17 changelog 列出的 14 个 commit；`fd78092..af9d944f19` 共 44 个，其余 30 个未核对。
  下次完整核对仍以 `fd780920613e541cbdfac41bf711583ed49f9249` 为基线。
- 采纳：`af9d944f19` 让推荐的 diff 导航 keymap 保留 count；本地 `[h` / `]h` / `[H` / `]H` 与 diff window 导航
  改为接受 count，契约见 [Git](../../../../spec/design/feat/git.md#hunk-navigation)；Git Files preview 的同名键位一并
  接受 count，见 [Git Files](../../../../spec/design/feat/git-files.md)。
- 不适用：
  - `3a807e2df9` 关闭 Ex 文件名展开后打开 revision/blame buffer。`era.m.git` 没有用 Ex 命令打开 buffer 或在 winbar
    显示文件名的入口；Diffview 的同类入口遵循 [公共路径使用规范](../../../../spec/design/yoz/canonical-path.md#使用规范)。
  - `98e478f9b6`、`c932f605ba` 修复 current-line blame 的读取竞态。本地 inline blame 绘制时重读窗口、光标与
    changedtick，以 cancellation token 丢弃过期结果，并在绘制时读取配置，不存在对应竞态。
  - `01c2e4effe`（inspect 的 Tree-sitter capture API）、`18afa45c4c`（移除 Neovim 0.11 兼容，util 只改注释）、
    `2f3c877325`（只改测试）：本地没有对应代码。
  - diff panel 内部重构 `eeb12bad24`、`6cee4b9af3`、`9c45cf52c4`、`f9daf28780`：本地不引入 diff panel。
- 待决定：`ec43a5bc12` 除 patch view 外，还让 word diff 对行数不等的 hunk 先用 linematch（上限 40）对齐再逐行比较。
  本地 `compute_hunk_word_diff`（`lua/era/m/git/diff.lua`）按位置配对，hunk preview 在改动行旁有插入时会错配：
  `local timeout = 30` 改为 `-- Network settings` 加 `local timeout = 60` 时，改动行没有高亮。该 commit 另含
  `git/blame.lua` 的 `no_such_path` fallback，主要服务 patch view，适用性未评估。
- 待核对：`43522561d6`（stage 后保留已展开的 fold）与 `27dbb8d4b0`（stage 最后一个 hunk 后文件留在原位）只按 diff panel
  排除，尚未核对本地 Diffview workspace 是否有同类问题。
- 验证：`hunk_nav_spec` 14 cases 通过，其中 3 个 count 用例针对改动前的 `hunk_nav.lua` 失败；Git Files 的
  `preview_spec` 以真实键位覆盖 `3]h`、`2]j`、`2[H`。隔离运行时中 `3]h`、`]h`、`2[H`、`4[j` 分别以 count 3、1、2、4
  调用导航。
