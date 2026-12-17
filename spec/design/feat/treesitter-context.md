# Treesitter Context

`era.dressing.treesitter_context` 在普通 source window 顶部固定显示光标所在语法结构的起始行（函数、类、条件与循环、
table、标题等），替代 nvim-treesitter-context。只适配本配置：cursor mode、多窗口、行号，不提供 topline mode、separator、
命令与配置项。开关为 `dot.context.plugin.treesitter_context`。Neovim 与 Neovide 启用；VSCode、Yozvim、Yuivim 不启用。

## 分层

| 模块                                     | 职责                                                                  |
| ---------------------------------------- | --------------------------------------------------------------------- |
| `era.dressing.treesitter_context`        | 准入、视图、事件、开关、更新调度与鼠标跳转                            |
| `era.dressing.treesitter_context.query`  | 光标处各层 LanguageTree 的祖先节点，及其 `context` query 范围         |
| `era.dressing.treesitter_context.layout` | 纯计算：由候选范围、屏幕行与高度上限选出要显示的源行                  |
| `era.dressing.treesitter_context.render` | 每个 source window 的 context float 与 gutter float：创建、复用与关闭 |

## 准入

Window W 显示 context 须同时满足：

- 开关打开；W 不是 float，`dot.win.is_sourcefile(W)` 成立，且不是 `previewwindow`。Diffview 的 diff pane 也满足这些条件，
  与 upstream 一致。
- W 的 buffer 有活动的 treesitter highlighter（`vim.treesitter.highlighter.active[bufnr]`）。context 来自该 highlighter 的
  LanguageTree，所以只在已启用 treesitter 高亮的 buffer 中出现。
- W 的高度（`nvim_win_get_height`，含 winbar）不少于 30 行，与 upstream 的 `min_window_height` 一致。
- W 的 buffer 的 `bufhidden` 不是 unload、delete 或 wipe。context float 也算该 buffer 的窗口，Vim 判断能否离开改动过的
  buffer（E37）时会把它算进去；离开之后关闭 float，又会按 `bufhidden` 卸载或清除 buffer，丢掉改动（实测）。

不满足时关闭 W 的全部 float：隐藏的 float 仍显示该 buffer。准入判断在视图键比较之前。
命令行模式（`getcmdtype() ~= ""`）中不更新，`CmdlineLeave` 时 schedule 一次更新（回调中命令行仍处于激活状态）。

## Context 来源

- Query group 为 `context`，来自 vendored `queries/<lang>/context.scm`。来源是 nvim-treesitter-context revision
  `67f432e59ebddc2a65535b81750cb68e73d11e01`（MIT license）。每个文件第一行是来源注释，许可原文在
  `licenses/nvim-treesitter-context.txt`。
- 收录范围：nvim-treesitter 安装的 parser（`ensure_installed`）中，upstream 提供 query 的 26 种；它们的 filetype 都在
  启用高亮的 `ensure_filetypes` 中。这 26 种是 bash、c、c_sharp、cpp、css、dart、diff、fish、glsl、go、html、javascript、
  json、latex、lua、make、markdown、python、rust、sql、toml、tsx、typescript、vim、xml、yaml。cpp 继承 c。
- Capture 语义与 upstream 一致，且只匹配以该节点为根的 pattern（`max_start_depth = 0`）：
  - `@context`：该节点是 context 节点，范围默认为节点首行；
  - `@context.end`：范围终止于该 capture 的起点；
  - `@context.final`：范围终止于该 capture 的终点。
- 范围按整行取：
  - 终点列为 0 时不含终点行；
  - 从末尾逐行去掉，直到剩下的不超过 20 行，且最后一行在终点列之前不全是空白。被去掉的行之后，按整行判断空白。
- 某种语言的 query 加载失败（例如 parser 升级后 node type 失效）时，只报告一次（`stl.reporter.error`），之后该语言视为
  没有 context。

## 视图与选取

视图取自 W 的 `winsaveview()`（topline、topfill、skipcol、leftcol、光标）与 `getwininfo()`（宽度、textoff）。

- 屏幕行：
  - 一行 R（不在 topline 之上）的屏幕行，是 R 的首个字符所在的屏幕行，从文本区第一行起算，0 起。计算方式为
    `topfill + nvim_win_text_height(W, { start_row = topline - 1, start_vcol = skipcol, end_row = R - 1, end_vcol = 0 }).all`。
  - R 就是 topline 时，结果为 topfill。但若 skipcol > 0，R 的首个字符已被 smoothscroll 滚出视图，此时公式会报错（start_vcol
    大于 end_vcol），所以单独处理：
    - 候选的起始行视同在 topline 之上；
    - 光标行没有空间放 context。
    本配置全局开启了 smoothscroll。
  - 这样 folds、wrap、virt_lines、diff filler 与 smoothscroll 都按实际显示计算。
  - 不用 `screenpos()`：它依赖窗口的 botline。跳转（`G`、`{count}gg`）后的 CursorMoved 中 botline 还未更新，`screenpos()`
    会返回 0（实测）。
- 布局键由 bufnr、topline、topfill、skipcol、leftcol、光标行、光标行的屏幕行、窗口高度、宽度与 textoff 组成；视图键是在
  布局键之外再加上 changedtick 与光标列。视图键不变时跳过重算。

选取步骤：

1. 高度上限 `max_h = min(ceil(H × 20%), cursor_srow)`，H 为窗口高度（同准入），`cursor_srow` 为光标行的屏幕行。所以
   context 不会遮住光标所在的屏幕行。
2. 候选：从 root 到最内层 injection，依次取包含光标的 LanguageTree。在每棵树中，取光标处的 named node 及其全部祖先，
   计算各自的 context 范围；没有 context 范围的节点不是候选。所有候选按起始行稳定排序：同一起始行保持原顺序，外层
   在前。
3. 依次处理候选，h 为已选范围的总高度。满足以下任一条件时选入：候选的起始行在 topline 之上，或者它的屏幕行
   小于 `min(max_h, h)`（即已被 context 遮住）。若与上一个已选范围的起始行相同，则替换上一个（取内层）。
4. 总高度超过 `max_h` 时从最外层开始裁剪：整段去掉，或者只保留它开头的若干行。

upstream 按 buffer 行计算，topline 与光标之间有 closed fold 时，context 会盖住光标行。

## 窗口模型

### Context float

- 每个 context 行一个 float，直接显示 W 的 source buffer：topline 定位到该行，高度 1，位于 W 文本区的第 i 行（在 winbar 之下）。
  `col` 等于 W 的 textoff，宽度为 W 的宽度减去 textoff，non-focusable，`zindex = dot.var.zindex.TREESITTER_CONTEXT`。
- 因为是正常窗口绘制同一个 buffer，treesitter 与 LSP semantic tokens 高亮、rainbow pairs、hipattern、diagnostics、
  inlay hints、conceal 与 hlsearch 都由 Neovim 原样绘制，不需要复制文本或重放高亮。context 行被编辑时，float 中的文本也同步变化。
- 每行单独一个 float，这样行上下的 virt_lines 不会挤占 context 行。W 为 `nowrap` 时，float 的 leftcol 与 W 同步。

### Gutter float

- W 有 gutter（textoff > 0）时，另开一个 gutter float，宽度等于 textoff。它显示一个 scratch buffer，由该 W 的 context 独占：
  - 随 gutter float 创建，`buftype=nofile`、`bufhidden=hide`、不 listed、`undolevels=-1`，filetype 为空，indentline 与 pairs
    都不处理这样的 buffer；
  - 关闭 W 的 float 时一并删除。
- 每行内容为 `nvim_eval_statusline(W 的 statuscolumn, { winid = W, use_statuscol_lnum = lnum })` 的结果，即 W 在该行的
  signs、Git、fold 与行号；relativenumber 相对 W 的光标计算，并计入 closed folds。W 未设置 statuscolumn 时，gutter
  留空：eligible 窗口都使用全局 statuscolumn。
- 求值结果中含 `LineNr` 的高亮组替换为 `TreesitterContextLineNumber`。
- Git signs 等由 decoration provider 在 redraw 中放置，statuscolumn 的缓存也在每次 redraw 开始时才清空，所以在事件中求值
  可能还拿不到 float 刚显示的行。为此，每次更新后把该窗口标记为待求值；本模块的 decoration provider 在 redraw 的
  `on_end` 中 schedule 这次求值，内容变化时才写入。直接 schedule 不够：从计时器或 schedule 回调中触发的事件再 schedule，
  会排在这次 redraw 之前（实测）。

### 高亮与标识

- 高亮：
  - context float 的 Normal 为 `TreesitterContext`；最后一行的 float 改用 `TreesitterContextBottom`，该组须是完整样式，
    包含 fg、bg 与下划线；
  - gutter float 的 Normal 为 `TreesitterContextLineNumber`，最后一行叠加 `TreesitterContextLineNumberBottom`。
- 标识：两种 float 都设置 `wintype = ux:treesitter-context`（`stl.e.WinTypeEnum.TREESITTER_CONTEXT`）与
  `N_WINLINE_DISABLED`。
- 复用：float 按行序复用，用 `nvim_win_set_config` 移动，多出的 float 隐藏（`hide`）而不关闭，避免滚动经过 context 边界时
  反复触发 `WinClosed`。隐藏的 float 只在 `redraw!` 时绘制（实测），但仍然会出现在窗口列表与 `win_findbuf()` 中。
  float 是否需要重新定位，按源行、leftcol 与 changedtick 判断：在 float 所显示的行之上编辑时，Neovim 会让它的 topline 随文本
  平移，只比较源行会留下显示错行的 float（实测）。
- 关闭：W 换 buffer、W 关闭、W 不再满足准入、开关关闭时，关闭 W 的全部 float。关闭分两步：
  - 先同步隐藏；
  - 再 schedule 关闭，并删除 gutter buffer。关闭不强制。
    - 若 float 是某个 buffer 的最后一个窗口，而这个 buffer 改动过、且 `bufhidden` 会卸载它，就不关闭，保留为隐藏的 float，
      并以 `stl.reporter.warn` 报告一次。关闭会卸载 buffer；开启 'confirm' 时则会弹出保存提示，选 No 就丢掉改动（实测）。
    - 窗口可以借 float 绕过 E37 离开这样的 buffer，例如离开前以 `noautocmd setlocal bufhidden=wipe` 修改选项。
    - 保留的 float 与普通窗口一样阻止所在的 tab 关闭，直到改动保存：`:q` 报 E5601，`:tabclose` 报 E445，从别的 tab
      关闭它报 E37（实测）。
    - 开关打开期间，保留的 float 在每次 `SafeState` 时重新检查，改动已保存或 buffer 又显示在别的窗口时关闭；开关关闭期间
      不检查，重新打开后的第一次 `SafeState` 再检查。

  在 autocmd 中关闭窗口时，被关闭 float 的 `WinClosed` 不会触发（WinClosed 不递归，其余事件默认也不嵌套），按窗口缓存的
  模块（例如 indentline 的 frame）就收不到清理。延后关闭时：
  - float 的 `WinClosed` 与源 buffer 的 `BufWinLeave`、`BufHidden` 都照常触发；
  - 后两者晚一个 tick；
  - 同步隐藏保证不会出现孤立的一帧。

## 事件隔离

Context float 是本配置中唯一显示真实 source buffer 的 float，所以须避免它进入其他模块的事件与按窗口逻辑：

- 创建时使用 `noautocmd`；window-local options 在 `nvim_win_call` 中以 `noautocmd setlocal` 设置，不触发 OptionSet。
- 设置 `eventignorewin=WinScrolled,WinResized`：float 自身的滚动与尺寸变化不进入 `v:event`。因此 WinScrolled 只反映真实窗口，
  `era.dressing.scroll` 也不会对 float 做动画。
- 不忽略 buffer 生命周期事件与 `WinClosed`（见上节的关闭方式）。
- 设置 `winpinned`：`:only`、`:fclose`、`:fclose!` 不关闭 context float，`:bdelete`、`:bwipeout`、`:bunload` 仍会关闭它们
  （均实测）。
- 新 float 会复制当前窗口的 window-local options，`style=minimal` 不重置 `diff`、`scrollbind`、`cursorbind` 与
  `foldmethod`，所以全部显式设置：
  - `nodiff`、`noscrollbind`、`nocursorbind`：float 不加入 diff，也不随 W 联动；
  - `winfixbuf`、`nofoldenable`、`foldmethod=manual`、`nowrap`、`nosmoothscroll`、`scrolloff=0`、`sidescrolloff=0`、
    `colorcolumn=`、`winblend=0`；
  - 不显示 number、sign 与 statuscolumn；
  - `list`、`listchars`、`conceallevel`、`spell` 跟随 W，更新时有变化才重设。
  Gutter float 同样设置 `eventignorewin`、`winpinned` 与其中不依赖 W 的选项。
- 锚定窗口关闭后，float 不会自动关闭：W 的 `WinClosed` 关闭它的 float。以 `noautocmd`，或在另一个 autocmd 的回调中关闭
  W 时，W 的 `WinClosed` 不会触发，所以每次 `SafeState` 时也回收锚定窗口已失效的 float（实测会一直残留在屏幕上）。

## 更新

- 更新在事件回调中同步完成。当前窗口的 `CursorMoved`、`WinScrolled` 都在 redraw 之前触发，所以 context 与正文在同一帧更新，
  `era.dressing.scroll` 的逐帧动画也是如此（实测逐帧一致）。
- 在本模块之后执行的回调可能再次改动视图，而 Neovim 在回调结束后才重新记录视图，这类改动不会再产生 WinScrolled（实测），
  靠两种方式补上：
  - `SafeState` 复查本轮更新过的窗口与当前窗口，布局键变了就再更新。`SafeState` 在同一轮循环中位于 WinScrolled 之后、
    redraw 之前。只比较布局键，不比较 changedtick 与光标列：Insert 模式下每次按键都会经过
    `CursorMovedI → TextChangedI → SafeState`，所以只有光标换行才重算，与 `CursorMovedI` 的约定一致。
  - `era.dressing.scroll` 在恢复动画起点的视图之后（`nvim_win_call` 返回后），同步触发 `User EraScrollRestore`
    （`data.winnr`），本模块随即更新该窗口。
    scroll 的这一步可能在它自己的 `SafeState` 回调中执行（例如 `n` 的 expr 映射有按键待处理时），而 autocmd 之间的
    执行顺序会随 scroll 开关重建而变，所以不依赖注册顺序。
- 触发条件：
  - `CursorMoved`、`WinEnter`：更新当前窗口；`CursorMovedI` 只在光标行变化时更新；
  - `TextChanged`：更新显示该 buffer 的窗口；
  - `WinScrolled`、`WinResized`：更新 `v:event` 列出的窗口；
  - `BufWinEnter`、`FileType`：立即更新显示该 buffer 的窗口，以便关闭旧 buffer 的 float；随后 schedule 一次强制更新，
    在 nvim-treesitter 启动 highlighter 之后；
  - `VimResized`、`TabEnter`：更新当前 tab 的全部窗口；
  - 开关打开：强制更新当前 tab 的全部窗口；
  - 相关 OptionSet（number、relativenumber、numberwidth、signcolumn、foldcolumn、statuscolumn、wrap、list、listchars、
    conceallevel、spell）：把当前 tab 的窗口标记为待强制更新，在 `SafeState` 中合并处理，避免 diffview 等连续设置选项时
    反复重算；
  - `DiagnosticChanged`：把显示该 buffer 的窗口标记为待求值 gutter；
  - `CmdlineLeave`：schedule 更新当前窗口。
- Parser：
  - 以光标位置为 range 调用 highlighter 的 LanguageTree 的 `parse(range, on_parse)`：3ms 内完成就直接使用新树，同一次调用中
    同步执行的回调不触发更新。
  - 否则先用现有的树。parse 完成后，schedule 一次显示该 buffer 的窗口的强制更新；超时（`TIMEOUT`）则不更新、不重试。
  - 不能在回调中直接更新：`_run_async_callbacks` 用 `ipairs` 遍历同一 range 的回调队列，在回调中对同一 range 再发起
    parse，新回调会被追加进正在遍历的队列并立即执行，形成同步死循环（实测）。
  - 同一棵 LanguageTree 有异步 parse 在途时，不再发起新的 parse：`_async_parse` 只按 range 去重，每个光标行都会新开一个
    协程，各自占用每 tick 最多 3ms。
  - 在途标记以 LanguageTree 为 weak key，回调（含超时）时清除；buffer 失效或 highlighter 重启后旧树被替换，标记随之失效。
- 缓存：以 TSTree 为 weak key，缓存 node id 到 context 范围的映射。编辑与重新 parse 都会替换 TSTree，缓存随之失效。

## 鼠标

Normal 模式下左键点在某个 context 行上时（屏幕行落在 context 范围内，列在 W 的宽度内）：

- 先记录 jumplist，再把光标移到对应源行的第 0 列，与 upstream 一致。conceal 与 inline virtual text 使屏幕列不等于虚拟列，
  所以不换算点击的列。
- 原点击被丢弃，否则它会穿透到 float 下方被遮住的行。
- 点在 W 右侧的竖直分隔线上时不拦截：`getmousepos()` 对分隔线报告的窗口仍是 W，列为宽度加一；拦截会让拖动分隔线变成跳转。
- 跳转会触发 `era.dressing.scroll` 的滚动动画，而手动点击的松开约在按下 0.1 秒后到达，正处于动画之中。scroll 让落在文本上
  的点击就地停止动画，`getmousepos()` 又把 float 上的点击报告为下方的文本，于是动画停在半路，光标留在中间行（实测）。
  - 所以按下落在显示中的 context float 上时，scroll 跳过这次点击的拖动与松开。
  - 由按下决定：动画中 context 随视图变化，松开时鼠标下未必还有 float。
  - 按下本身仍按 scroll 对点击的规则停止进行中的动画：这次点击放置了光标，之后的帧不应再移动它。

## 与其他模块的边界

Context float 显示 W 的 buffer，所以按 bufnr 枚举窗口的代码与 decoration provider 都会看到它。审计 `lua/` 下全部窗口枚举
与 decoration provider 的结论如下：

- 需要 guard：
  - `era.m.image.placement` 按显示该 buffer 的窗口限制图片尺寸。如果算上高度为 1 的 float，W 中的图片会被压成一行。
    枚举时跳过 non-focusable 窗口。
  - `era.nvim.win` 的 tmux 导航把 tab 内最后一个窗口当作最后一个 split。float 排在所有 split 之后，所以改为取最后一个
    非 float 窗口。upstream 的 float 已经会触发这个问题；本模块隐藏而不关闭 float，float 会一直留在列表中，所以必须修。
  - `era.dressing.scroll` 会为显示可滚动 buffer 的任意窗口建状态，并在每次移动光标时刷新这些状态。`get_state` 跳过
    `focusable == false` 且 wintype 为 `ux:treesitter-context` 的窗口。只按 non-focusable 判断不行：completion 的文档 float
    虽然 non-focusable，却由 `<C-f>`/`<C-b>` 滚动，现在有动画。
  - `era.dressing.winline` 的 `render()` 在 `is_sourcefile` 检查之前就处理 `diffview://` buffer，会给窗口设 winbar；
    经由全窗口刷新到达 float 时会覆盖 context 行。在入口处跳过 non-focusable 窗口；浮动终端是 focusable 的，不受影响。
  - flash.nvim 的 `search.exclude` 被本配置的 filetype 列表整体替换（`vim.tbl_deep_extend` 不合并列表），丢掉了
    "排除 non-focusable 窗口"的默认规则。于是 flash 会在 context float 中放 label，跳转后会进入 float。
    在 `era.plugin.flash` 中补回这条规则。
- 期望的行为：indentline 在 context 行画出与 W 中相同的缩进线；rainbow pairs、matchparen、hipattern 按 buffer 绘制，
  也会出现在 float 中。
- 无影响：
  - indentscope 与 dim 只作用于当前窗口；
  - virtcolumn 跳过非当前的 float，与 upstream 一样，在 context 行上留空；
  - Git signs 在 float 中不可见（`signcolumn=no`），gutter 改从 W 求值；
  - `era.m.git.hunk_nav` 按 `diff` 选窗口对，float 设置了 `nodiff`，不会被选中；
  - nvim-treesitter 与 `era.m.lsp.event` 会给 float 设 foldexpr，`foldmethod=manual` 下不生效；
  - `era.m.image.inline` 与 `era.m.image.doc` 把 float 显示的行及其前后各一行算作可见，多处理少量行，结果不变；
  - treesitter highlighter 的 `on_start` 也为每个 float（含隐藏的）收集 range；
  - 其他枚举或者检查 bufnr 与 view 归属，或者已经过滤 float，或者经 `dot.win.is_*` 排除了该 wintype。
- render-markdown.nvim 把 float 的行算进可见范围，但只在事件窗口的范围超出上次范围时重新渲染。所以 context 中的标题
  有时显示为渲染结果，有时为原始文本。upstream 始终显示原始文本，这不是回归。

## 与 nvim-treesitter-context 的差异

- 选取按屏幕行计算，closed fold、wrap 与 virt_lines 不会让 context 盖住光标。
- Context 行由 Neovim 直接绘制，高亮与正文一致，也会显示 decoration provider 绘制的内容；`list`、`listchars`、`spell` 跟随 W。
- 更新同步进行，没有 150ms 节流；光标在 Insert 模式下换行时也会更新，upstream 只在滚动时更新。
- 准入要求 buffer 已启动 treesitter 高亮，upstream 只要求有 parser。
- W 有 textoff 就显示 gutter（例如只有 signcolumn），内容是 W 的 statuscolumn；upstream 只在开启 number 时渲染行号。
- Gutter 中由 redraw 放置的 signs，要到下一次 gutter 求值才出现（见 Gutter float）。

## 取舍

- 不采用 upstream 的 scratch buffer 复制：decoration provider 的 ephemeral 高亮（rainbow pairs）、非 `nvim.` namespace 的
  extmark（hipattern），以及只给已绘制行打 mark 的 semantic tokens（`STHighlighter:on_win`），都无法完整复制到 scratch buffer。
- Gutter 仍用 scratch buffer：float 自己的 statuscolumn 会按 float 的光标计算 relativenumber，也拿不到 W 的 fold 信息；
  按 W 求值才能与 W 的 gutter 一致。
- 关闭采用"同步隐藏、延后关闭"，而不是在 autocmd 中同步关闭：后者会漏掉 float 的 `WinClosed`。
