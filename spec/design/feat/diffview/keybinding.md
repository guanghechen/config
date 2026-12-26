# Diffview 快捷键

快捷键按 `view -> pane -> active preview` 三层解析：

- `view` 决定 workspace 或 standalone commits 的全局行为。
- `pane` 决定 Changes、History、Commits、Filetree 或 SBS 的局部行为。
- workspace SBS 根据最后一次 selection 的来源，将 preview action 分发给 Changes 或 History。

## 全局入口

- `<leader>gg`：打开 repository Git workspace。
- `<leader>gf`：打开当前文件的独立 File History。
- `<leader>er`：在 navigation pane 定位当前项；已聚焦目标 pane 时隐藏它。
- `<leader>et`：workspace 中切换完整 sidebar；standalone commits 中切换 Commits pane。

## 通用约定

- `g?`：显示快捷键帮助，规则同 [Explorer](../explorer/README.md#默认键位)；SBS buffer 另见
  [共享 SBS buffer 契约](#共享-sbs-buffer-契约)。
- `K`：hover，显示当前项的详情：Changes 为文件详情，History 与 Commits 为 commit details。
- `<C-a>r`：刷新当前 view；aliases 为 `<D-r>`、`<M-r>`。
- `<C-j>` / `<C-k>`：选择下一个 / 上一个 domain item。
- `gf` / `gF`：在已有普通 tab / 新 tab 打开当前文件。路径拼接与 Ex 文件名参数遵循[公共路径使用规范](../../yoz/canonical-path.md#使用规范)。
- `zC` / `zM`：关闭当前 tab 的所有 diff folds。
- `zO` / `zR`：打开当前 tab 的所有 diff folds。
- 侧栏的 `l` / `h` / `zl` / `zh` 与方向键遵循[树键位](../tree-keys.md)；SBS 不绑定这些键，`za` / `zc` / `zo` 保留原生
  diff fold。
- `tz`：切换默认 diff fold policy，并应用到当前 tab。
- Fold 键都作用于 tab 唯一的 fold policy：workspace 中在 Changes、History 或 SBS 按下效果相同，见
  [Diff fold 状态](README.md#diff-fold-状态)。
- `t2` / `t3` 的 viewtype 与 compact paths 是所有列表 pane 共用的持久 flag：在任一 pane 或 tabline 切换后，当前 tab 的
  列表 pane 立即按新值重绘，tabline 随之刷新。
- `t*` 开关键的分配与上标见[开关键](../toggle-keys.md)。

## Git Workspace

### Changes pane

- `<CR>`、`<2-LeftMouse>`：选择文件或切换目录展开状态。
- `l` / `h`：`l` 展开目录或选择文件；`h` 折叠展开的目录，否则折叠 parent 目录并跳过去。`zl` / `zh` 为递归版本。
- `]p` / `[p`：聚焦下一个 / 上一个侧栏 pane（Staged → Unstaged → History，两端循环）；沉浸时切换显示的 pane。
- `z;`（Normal / Visual）：切换侧栏沉浸，见[布局](layout.md#沉浸模式)。
- `<Tab>`：空操作，不回落到全局 `<C-i>` 的 jumplist 跳转。
- `J`：空操作；原生的合并行在只读的 Changes 中只会报 E21。
- `<C-j>` / `<C-k>`：选择下一个 / 上一个 file diff。
- `[i` / `]i`：跳到 parent / last child-or-sibling。
- `gs` / `gu`：stage / unstage 当前文件或目录。
- `gr`：discard 当前文件改动。
- `oc`：复制当前文件路径。
- `K`、`oi`：显示当前文件的详情，与 Explorer 的 `oi` 一致。
- `gf` / `gF`：打开当前文件。
- `zC`、`zM`、`zO`、`zR`：控制当前 tab 的所有 diff folds。
- `t2`：切换 tree/list viewtype。
- `t3`：切换 compact directory paths。
- `tz`：切换默认 diff fold policy。
- `tu`：切换 untracked files。
- `q`：关闭 Diffview。

Changes 与 History pane 支持鼠标滚轮。

### History pane

History 显式定义以下 bindings，不继承 standalone commits 的 layout controls：

- `<CR>`、`<2-LeftMouse>`：选择 commit/file，或切换 expanded commit 下的 directory。
- `l` / `h`：`l` 展开 commit 或 directory、在 file 上选择；`h` 折叠展开的 commit 或 directory，否则折叠 parent
  并跳过去。`zl` / `zh` 为递归版本，`zl` 在未加载文件的 commit 上先加载。
- `s`：将当前 commit 设为 active commit。
- `<Tab>`：空操作，同 Changes pane。
- `]p` / `[p`：聚焦下一个 / 上一个侧栏 pane；沉浸时切换显示的 pane。
- `z;`（Normal / Visual）：切换侧栏沉浸。
- `<C-j>` / `<C-k>`：选择下一个 / 上一个 commit。
- `[[` / `]]`：上一页 / 下一页。
- `[i` / `]i`：跳到 parent / last child-or-sibling。
- `K`、`gK`、`oi`：显示 commit details。
- `g/`：按 hash prefix 或 commit message 搜索并跳转。
- `oc`：复制当前 file/directory path。
- `yy`：复制完整 commit hash。
- `gH` / `gL`：折叠 / 展开所有 commits。
- `gf` / `gF`：打开当前 commit file。
- `gR`：将文件恢复到当前 commit 版本。
- `t2` / `t3`：切换 viewtype / compact paths。
- `tz`、`zM`、`zR`：控制当前 tab 的 diff folds，与 Changes 共用同一 policy。
- `q`：关闭 Diffview。

`P`、`p1..p5`、`pp` 仅属于 standalone commits，不得出现在 workspace History。

### SBS pane

- `<C-j>`、`<C-k>`、`gf`、`gF` 根据 active preview 分发给 Changes 或 History；fold actions 不分发，作用于 tab 的 fold
  policy。
- `gs`、`gu`、normal/visual `ghu` 仅在 Changes preview 中执行 workspace mutation。
- `]p` / `[p`：聚焦 preview 所属的侧栏 pane，即 History 或当前 entry 所在的 Changes pane；它隐藏时聚焦其他可见
  pane，沉浸时它取代当前 pane。不在 SBS 中执行 Neovim 原生的 put。
- `tu` 始终切换 workspace 的 untracked files。
- refresh 同时更新 Changes 与 History。

## 独立 Commits / File History

### 视图布局控制

`P`、`pp` 与 `p1`…`p5` 切换布局，按键与布局的对应见[布局设计](layout.md#独立-commitsdiffview_commits)。
这些 bindings 与通用 refresh、commit navigation、fold actions 一起应用于 standalone view 的各个 pane。

### Commits pane

Commits pane 使用与 workspace History 相同的 commit-domain bindings，并额外获得上述 layout controls。
File History 与布局 5 中，`<CR>` 选择 commit 即打开它，`l` 因此在已展开的 commit 上执行同样的选择。

### Filetree pane

- `<CR>`、`<2-LeftMouse>`：选择文件。文件树列出当前 commit 的文件，选中的文件成为当前文件；布局 5 没有 SBS，随之切到
  布局 2（Commits 在左）显示其 diff，`p5` 回到文件树。
- `l` / `h`：`l` 同 `<CR>`；文件树没有折叠，`h` 跳到 parent。
- `gf` / `gF`：打开文件。
- `gR`：将文件恢复到当前 commit 版本。
- `t2` / `t3`：切换 viewtype / compact paths。
- `q`：关闭 Diffview。

### SBS pane

- `zC`、`zM`、`zO`、`zR`：控制所有 diff folds。
- `gf` / `gF`：打开当前文件。

## 共享 SBS buffer 契约

SBS buffer 可以跨 Diffview tabs 复用，因此不能持有安装时的 view context：

1. Buffer-local expression mapping 只保存 key、mode 与 context-neutral description。
2. Expression 层根据当前 tabtype 重新解析 workspace 或 standalone commits context。
3. 当前 context 支持该 key 时返回 `<Plug>`，由普通 mapping 在 `textlock` 外执行 action；workspace 的分发键再按
   active preview owner 选择 Changes 或 History。
4. 当前 context 不支持该 key 时直接返回原 lhs，保留 Neovim 原生 count/register 语义；不得静默 no-op。
5. 工作区文件（unstaged preview 右侧）是用户自己的 buffer，不是 Diffview 的 SBS buffer。Buffer-local mapping 对该
   buffer 的所有窗口生效，因此它只在光标位于显示它的 SBS window 时借用上述 mappings：光标离开、preview 换走它或
   session 关闭时收回。该 buffer 自有的同名 buffer-local mapping 保持不变，收回只删除借出的部分。Diffview 之外显示
   同一文件的窗口始终保留用户的 mapping，例如全局 `<C-a>r`、`<C-j>`、`<C-k>`。
6. `g?` 的 Current pane 只列当前 context 支持的 SBS key，buffer 的其他 mapping 照常列出。Buffer 上留着各 view
   装过的 key，当前 context 不支持的按第 4 条返回原 lhs，不列出；它们仍遮住同名全局 mapping，Global 中也不列出。
