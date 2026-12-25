# Git Files 设计

Status: Design。入口代码位于 `lua/era/m/git_files/`，树视图为 `era.view.GitFiles`（`lua/era/view/git_files.lua`）。
`era.fn.find_git`（命令 `Ffindgitnotcommitted`，默认 `<leader>3` 与 `<leader>fg`）创建并切换唯一的
`era.m.git_files.Widget`。共享 Result / Preview surface 见 [Picker / Searcher Surface](picker-surface.md)，
结果集通用约束见 [Treeview 结果集](results.md)，Git 查询与 index 队列见 [Git](git.md)。

## 布局

- 浮窗铺满编辑区：从左上角起覆盖 tabline，占满全宽，向下止于全局 statusline 之上，statusline 与命令行保持可见。
- Widget 复用 Result / Preview surface 与 `era.view.GitFiles`，不依赖 Picker composer。左栏从上到下为单行 inputbox、
  Staged、Unstaged；右栏为跨越整个左栏高度的单个 diff preview，不按左栏分段。
- 输入框高度固定为一行，两棵树分配剩余高度，各自拥有 native Data/State/View，独立保存展开、选择、
  当前子目录、光标与滚动位置。空组仍保留窗口和零文件数标题。
- `z;` 切换左栏的[侧栏沉浸](maximize.md#侧栏沉浸)，保留 inputbox 与最近使用的树；另一棵树的浮窗隐藏，wincmd 与鼠标
  都不能进入，滚动位置也保持不变。进入另一棵树（`]p` / `[p`、inputbox 的目标切换，或 stage / unstage 清空
  来源 pane 后的转移）时两者互换。模式随 widget 保留，重开浮窗不重置。
- 四个 pane 组成一个连续圆角外框，共用单线分隔，不显示 footer。下方 pane 的顶边承担左栏的横向分隔，
  左栏的右边承担 preview 的竖向分隔；只有整个浮窗的四个外角使用圆角。沉浸模式下显示的树承担左栏底边。
  Preview 收起或恢复时同步更新边框连接。
- 两棵树不显示 winbar。顶边左侧依次放标记位、名称、刷新 / index 操作状态（`Refreshing…`、`Updating index…`、
  `Refresh failed`）、文件数、新增 / 删除汇总与 unknown 文件数；右侧放当前行 / 可见总行数，空树显示 `0 / 0`。
  标记位以 `stl.icon.ui.ArrowPresent` 标出最近使用的树（inputbox 的首选目标，见[输入与过滤](#输入与过滤)），另一棵在该位置
  保留边框线，名称位置不变。光标、过滤、折叠、缩放与最近使用的树切换后同步更新。窄窗口优先保留位置计数，左侧文字按剩余宽度截断。

## 数据与刷新

- 一次 `era.m.git.status.collect({ include_numstat = true })` 提供两侧路径、status 与 numstat。Mixed 文件在两边各出现一次；
  Staged 统计 HEAD → index，Unstaged 统计 index → worktree。文件、目录与 pane 总计只使用对应侧的变更，
  目录 status 是本侧子树的 code union。标题统计整组文件，路径过滤与子目录切换不改变总计。
- Untracked 属于 Unstaged，标记为 `?`；其行数统计由 [Untracked 行数统计](git.md#untracked-行数统计) 补齐，
  不修改真实 index。Binary 或无法取得的统计显示 `—`，含未知统计的目录显示 `?`，标题显示 unknown 文件数；
  不将未知统计解释成零。
- 两侧 producer 与 metadata 均在私有准备阶段完成，按 2 ms 时间片让出主线程；只有两侧都准备成功才接管 records。
  相同路径复用 producer topology，存活节点保留 native identity 与导航状态。Metadata 随 data revision / Frame 发布，
  后台刷新不把新 status 绑定到旧 buffer 行。
- Git status 与行数统计只通过 viewport decorations 右对齐绘制，不进入正文或路径匹配。两棵树共用新增、删除和 status
  列宽：新增 / 删除数值右对齐，status 左对齐，有未知统计时统一预留标记列。列宽由两侧总计计算，随 metadata 一起发布；
  过滤、折叠和滚动不改变列位置。两棵树都以 Treeview 的 `reserve_selection` 保留 selection 标记列，只有一侧有选择时
  两侧列位置仍然一致。
- 打开与 `R` 触发刷新；`DirChanged` 只在浮窗可见时触发，Git refresh 事件只在可见且没有 index 写入时触发。
  每次刷新持有 workspace 和 cancellation token；新刷新、hide 与 dispose 取消旧请求，旧请求不能重新打开窗口。
  必需的 status 查询失败时保留旧树，标题显示 `Refresh failed` 并禁止 stage / unstage，直到下一次刷新成功。
- 切换 workspace 时清空 query，两棵树的子目录回到 workspace root。

## 输入与过滤

- Inputbox 的内容实时作为 [fzf 语法](../yoz/fuzzy.md#查询语法)、smart-case 的路径 query 同时过滤两棵树；
  输入中的 CR / LF 归一化为空格。
  隐藏后重开保留 query。过滤后的树保留连接祖先。
- 打开后焦点在 inputbox（Normal）。Inputbox 驱动一棵目标树，在打开时以及 inputbox 的移动键、`<CR>`、`<Tab>` 与行操作
  触发时解析：首选树有可见行时取首选树，否则取另一棵有可见行的树，两棵都没有可见行时保持首选树。打开时首选 Staged，
  之后首选最近使用的树；解析出的目标树成为最近使用的树，preview 随之切换。
- Inputbox 中 `j` / `k`（Normal）以及 `<Down>` / `<Up>`、`<C-j>` / `<C-k>`（Insert / Normal）按 count 逐行移动目标树的光标，
  `gg` / `G`（Normal）移到首行 / 末行，有 count 时移到该行。移动停在边界、不循环；焦点与 mode 不变，位置计数与 preview 随之更新。
- `/` 聚焦输入并进入 Insert；inputbox 中 `]p` / `[p`（Normal）分别进入 Staged / Unstaged；
  `<Tab>`（Insert / Normal）切换目标树当前行的选择，目标树成为最近使用的树；`<S-Tab>`（Insert）为空操作，不向 query
  插入缩进。
- Inputbox 中 `<CR>`、`<C-l>`、`<C-h>`（Insert / Normal）作用于目标树的当前行，效果分别与在树中按下 `<CR>`、`l`、
  `h` 相同：目录展开或折叠时焦点与 mode 不变，文件打开并关闭浮窗。它们以按键时的 query 为准：先取入 inputbox
  的内容，两棵树尚未显示该 query 时在按键内原地等待发布（最长 1 s），再解析目标树与当前行，紧跟 query 输入的键
  因此不会作用于旧结果（`TextChangedI` 的时机见 [Picker 按键与查询同步](picker-surface.md#picker-按键与查询同步)）。
- 树 pane 中作用于当前行的 `oc`、`oi` / `K`、`oe`、`of`、`os`、`oo`、`zl`、`zh` 与 `<C-q>` 在 inputbox（Normal）中同样可用，
  作用于目标树，效果与在树中按下相同。`gs` / `gu`、`t3` 等会与编辑 query 冲突的键只在树 pane 中。
- `t3` 切换目录压缩，默认开启；`t*` 开关键的分配见[开关键](toggle-keys.md)。

## 键位

树 pane（Normal；标注 Visual 的同时绑定 Visual）：

| 按键                                            | 动作                                                                |
| ----------------------------------------------- | ------------------------------------------------------------------- |
| `<CR>`                                          | 目录切换展开；文件在当前 tab 的源文件窗口打开并关闭浮窗             |
| `l` / `h` / `zl` / `zh`                         | 见[树键位](tree-keys.md)；文件的打开同 `<CR>`                       |
| `[i` / `]i`                                     | 父行；最后直接子项或兄弟                                            |
| `.` / `<BS>` / `gw`                             | 以光标目录为子目录 root；父目录；workspace root，均不越过 workspace |
| `<Tab>`（Visual）                               | 切换当前行或 Visual 范围节点自身的选择                              |
| `gs` / `gu`（Visual）                           | Unstaged 中 stage；Staged 中 unstage                                |
| `oc`（Visual）                                  | 复制目标路径                                                        |
| `oe` / `of` / `os` / `oo` / `oi`、`K` / `<C-q>` | Find Explorer；查找文件；内容搜索；system open；文件详情；quickfix  |
| `/` / `R` / `tp` / `t3`                         | 聚焦输入；刷新；切换 preview；切换压缩                              |
| `z;`（Visual）                                  | 切换左栏沉浸模式                                                    |
| `]p` / `[p`                                     | 按 inputbox → Staged → Unstaged 循环聚焦，两端循环                  |
| `q`（Visual）                                   | 关闭浮窗                                                            |
| `g?`                                            | 快捷键帮助                                                          |

- 树 pane、输入框与 preview 都用 `g?` 显示快捷键帮助，规则同 [Explorer](explorer/README.md#默认键位)。
- 打开文件前检查 worktree 中文件存在；缺失时提示并保留窗口。
- `oe` / `of` / `os` 以光标目录（文件取其父目录）为起点并关闭浮窗；`<C-q>` 使用可见标记或当前行的文件列表。
- 树 pane 的 Treeview View 关闭 core 默认键位（`keymaps = false`），因此没有 `<Esc><Esc>` 清除选择；
  stage / unstage 成功后清除本次操作节点的选择。
- Preview 中 `q` 关闭、`tp` 收起 preview，`<Tab>`（Normal / Visual）为空操作，不回落到全局 `<C-i>` 的 jumplist 跳转；
  `]h` / `[h`（别名 `]H` / `[H`、`]j` / `[j`）
  跳到下一段 / 上一段连续新增或删除行的首行，与普通 buffer 的 hunk 导航一致：接受 count，一个 `@@` 块可含多段，
  两端循环，光标在某段内时向前跳到上一段；
  inputbox 中 `<C-c>`（Insert / Normal）与 `q`（Normal）关闭，`tp` 切换 preview，`z;`（Normal）切换左栏沉浸模式。
- 四个 pane 都沿用 Picker 的 `<C-a>h/j/k/l` 与刷新键 `<C-a>r`，以及 `Cmd` / `Alt` 别名，覆盖 Insert / Normal / Visual mode。
  左栏上下依次导航 inputbox → Staged → Unstaged，沉浸模式下为 inputbox → 显示的树；向右进入已显示的 preview，
  preview 向左返回之前的左栏 pane（包含 inputbox）。
  浮窗边界在非 zen 的 tmux 环境转交 `stl.tmux.change_pane`；无 tmux 或 zen mode 时，左栏上下边界循环，
  preview 向右返回之前的左栏 pane，其余无相邻 pane 的方向不移动。
- 鼠标滚轮滚动指针下的 pane，焦点不变。树的 cursor 按 Neovim 规则留在窗口内并成为该树的当前行，位置计数随之更新；
  滚动最近使用的树时 preview 随当前行切换。
- Insert 只属于 inputbox：用键盘或鼠标把焦点移到树或 preview 时都退出 Insert；关闭时仍在 Insert 的同样退出，返回
  原窗口时原地退出，光标不左移，与 [Picker / Searcher](picker-surface.md#finder-与-basiccomposer) 一致。`i_CTRL-O`
  执行命令期间挂起的 Insert 同样算作 Insert。

## Stage 与 unstage

- `gs` 只在聚焦 Unstaged 时 stage，`gu` 只在聚焦 Staged 时 unstage；index 写入、刷新进行中、刷新失败或 workspace
  已改变时不执行。尚有排队的选择时先等待其发布。
- 操作目标来自输入 Frame：Visual 范围的全部行；否则为可见标记；都没有时为当前行。目录展开成该 pane 中符合
  已发布路径过滤的 changed files，包含折叠后代，去重后执行。排队中的过滤结果不能扩大旧 Frame 的操作范围。
- 写入经 `era.m.git.index.transfer` 作用于捕获的 workspace，Git 命令、pathspec 与失败提示见
  [整个文件的 transfer](git.md#整个文件的-transfer)；rename 同时处理新旧路径，copy 不操作 source。
- 完成后刷新两边，保留存活节点的导航状态；来源 pane 清空且仍聚焦时转到另一边。成功写入后同时刷新 Git index 状态。
- 已提交到 index 队列的操作继续作用于捕获的仓库，关闭窗口不取消写入。

## Diff preview

- `tp` 切换右侧只读单栏 inline diff preview，默认显示；编辑器窄于 88 列时暂时隐藏。关闭 preview 窗口等同收起。
- Statuscolumn gutter 左列为旧行号、右列为新行号，后接 `+` / `-` 标记；新增 / 删除缺失的一侧留空，行号固定在窗口左侧，
  不随正文水平滚动。删除行与新增行使用整行底色，成对替换行叠加 Git word diff 高亮；正文保留文件语法高亮。
- Git 文件头不进入正文；每个 hunk 以独立底色的原始 `@@ … @@` 行作为标题，保留范围和函数上下文。
  Binary、仅 rename / copy、空文件新增或删除、mode 变更显示简短描述，未合并文件提示先解决冲突；
  缺失末尾换行通过行尾注记展示。
- 只有 preview 可见且光标目标稳定后才查询 Git，比较对应侧：Staged 使用 `--cached`，untracked 以 `--no-index`
  对比空文件并接受 exit code 1，rename 同时传入旧路径。禁用 external diff 与 textconv，单次查询限时 10 s，
  保留最多 256 KiB / 4000 行并标记截断。
- Git 失败或被信号终止时不显示已读到的部分 diff，只显示一行 `Diff unavailable: <stderr>`；stderr 为空时，超过限时
  显示 `Diff unavailable: timed out`，被其他信号终止显示 `Diff unavailable (signal N)`，其余显示
  `Diff unavailable (exit N)`。
- 切换文件或侧、刷新、hide 与 dispose 取消旧查询；迟到结果必须通过 token、workspace 和可见性检查，不能覆盖新目标。

## 关闭

`q`、`<C-c>`、关闭 inputbox 或任一树窗口，以及离开 tab 都关闭整个浮窗；关闭时取消进行中的刷新。
经 `q`、`<C-c>` 或再次切换关闭且焦点在浮窗内时返回打开前的窗口；关闭窗口与离开 tab 不改变焦点。浮窗关闭后保留 widget、两棵树的 native State 与 query，再次打开时刷新。
