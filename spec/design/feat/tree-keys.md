# 树键位

Explorer、Git Files 与 Diffview 的树 pane，以及 Picker（tree / filetree）与 Searcher 的结果区，用同一组键展开、
折叠与打开节点。各界面的文档只写本约定未覆盖的键与例外，并链接本文。

## 动作

| 键              | 动作     |
| :-------------- | :------- |
| `l` / `<Right>` | 前进一步 |
| `h` / `<Left>`  | 后退一步 |
| `zl`            | 递归展开 |
| `zh`            | 递归折叠 |

- 前进一步：按键时只判断光标节点能否前进一步，能则前进一步后停止。折叠的可展开节点先展开自身；已展开或不可展开、
  且自身可打开的节点打开；其余不动。展开后不移入首个 child。
- 打开由界面定义：文件打开，位置跳转，LSP symbol 跳转，Diffview 文件显示 diff，Diffview File History 与 layout 5
  中的 commit 执行其 `<CR>` 的选择。带位置子项的文件节点因此先展开位置，再按一次打开文件。
- 后退一步：光标节点已展开则折叠自身；否则折叠父节点并把光标移到父行，到 display root 停止。
- 递归展开：光标节点可展开时展开整棵子树，语义见 [Treeview expansion](../ux/treeview/expansion.md#普通与递归操作)；
  其余不动，不打开节点。
- 递归折叠：目标与后退一步相同，折叠目标的整棵子树；目标不是自身时光标移到目标行。
- 四个动作只作用于光标节点，不读取逻辑选区。打开选区使用界面的其他键：Explorer 为 `o<CR>`，Picker 与 Searcher
  为 `<Enter>` / `w`。
- Treeview 的 List 投影中行不随展开状态显示：前进一步只打开可打开的节点，其余动作不执行。Diffview 的 list
  viewtype 只平铺 commit 下的文件，仍是 Tree 投影，commit 照常展开折叠。
- 连续按键中，后一个键按前一个键产生的展开状态判断目标。例外：
  - Explorer 的每次按键捕获按键时的 frame 与行，展开还是打开按捕获的行决定，折叠目标由 native owner 按提交顺序
    解析，见 [Explorer 导航与输入时序](explorer/README.md#导航与输入时序)。
  - Diffview 展开 commit 时先异步准备其文件，准备期间的后续按键按展开前的状态判断。
- `<CR>` 与双击沿用各界面的定义，不属于本约定。

## 模式与输入框

- 树 pane 与结果区只在 Normal 绑定这些键。`zh` / `zl` 在这些 buffer 中取代全局的横向滚动，Visual 保留全局映射。
- Picker 与 Searcher 结果区的 `<Right>` / `<Left>` 在 Visual 中同样作用于光标节点。
- 输入框中 `h` / `l` 编辑文本，改用 `<C-l>` 前进一步、`<C-h>` 后退一步（Insert / Normal，Picker 与 Searcher
  另含 Visual），`zh` / `zl` 只在 Normal 生效。范围是 Picker 与 Searcher 的 finder、Searcher 的 replacer，以及
  Git Files 的 inputbox，后者作用于其目标树。Picker 与 Searcher 结果区也接受 `<C-l>` / `<C-h>`。

## 例外

- Diffview Filetree pane 没有折叠：`l` / `<Right>` 选择文件，`h` / `<Left>` 跳到父行，不绑定 `zh` / `zl`。
- Diffview SBS 不绑定这些键，`h` / `l`、`zh` / `zl` 与 `za` / `zc` / `zo` 保留 Neovim 原义。
- [Find Explorer](explorer/find.md) 是平铺的目录浏览：`l` 打开文件或进入目录，`h` 返回父目录，不适用本约定。
