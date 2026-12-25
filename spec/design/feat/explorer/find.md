# Find Explorer 设计

Status: Design。定义 picker 内的单目录浏览与单项文件操作。

`find-explorer` 以 `BasicComposer` 组合窗口，`era.view.Directory` 直接连接 Rust Filetree Data、State 与 View。
入口为 `lua/era/fn/find-explorer.lua`。主结果和目录 preview 均使用 [native Treeview](../../ux/treeview/README.md)。

## 入口与状态

命令 `Ffindexplorer` 接受可选 `filepath`；函数入口为 `era.fn.find_explorer(specified_filepath)`。
显式相对参数按每次调用窗口的当前 CWD 解析，遵循 `:cd`、`:lcd` 与 `:tcd`；最近浏览目录独立保留。
初始目录按以下顺序选择，再异步打开目录并 focus：

1. 参数是已有目录：使用该目录。
2. 参数是已有文件：使用其父目录。
3. 否则尝试当前 tab 的 sourcefile window。
4. 仍未解析到目录时保留最近目录；其初始值为 CWD。

核心状态由共享 Filetree Data 与主结果 State 持有；query 和 fuzzy/regex/case-sensitive 开关保留 Observable。
主结果是当前目录的单层 List（`list_depth=0`、`list_text="label"`），不创建 Lua 目录缓存或行映射；
有界遍历、上下文行与目录 suffix 的通用规则见 [Treeview projection](../../ux/treeview/projection.md#list-正文)：

- 首行 `../` 是入口上下文行（`context_label`），以该标签参与 query 过滤，`Enter` 执行 parent 导航。
- 目录 label 追加 `/`（`branch_suffix`），因此 `folder/` 查询和 UTF-8 spans 与实际显示一致。

所有路径遵循 [Filetree path/resource 契约](../../ux/filetree/README.md)。进入目录时按资源 NodeId 切根；
异步定位校验 navigation sequence，不能覆盖用户较新的光标输入。旧 Frame 保持自己的资源解释。
目录 preview 使用同一 Data 的独立 State，只读取选中目录的直接 children。
权限、size、日期、owner/group 由 worker 按 viewport 格式化，不重新 stat；icons 与高亮仅在 viewport 生成。
`../` 的这些字段来自同一 Frame 捕获的父目录 metadata，与其导航和文件路径动作一致。

## 动作与按键

Finder/result 使用同一组动作键；`a`、`l`、`h` 只在 result window 生效，finder 中仍用于编辑 query；`c` 优先在 result window 生效。

查询与三个匹配开关经 64 ms debounce 后提交过滤。表中动作与双击打开以按键时的查询为准，
规则同 [Picker 按键与查询同步](../picker-surface.md#picker-按键与查询同步)：先把 Finder 内容同步到查询；过滤未覆盖当前查询或 debounce 未到时立即过滤，
并在按键内等到结果视图画出这次过滤（超时 1 s）再取光标行。等待期间 picker 关闭则不执行动作。

| 按键              | 动作                     |
| ----------------- | ------------------------ |
| `Enter` / `l`     | 打开文件／进入目录       |
| `Backspace` / `h` | 返回父目录               |
| `a`               | Create（result window）  |
| `od`              | Delete                   |
| `c`               | Copy To Path：复制到路径 |
| `or`              | Rename：同目录重命名     |
| `oc`              | Copy Path Menu           |
| `oa`              | Add To AI                |
| `oi`、`K`         | File Info：文件详情      |

本工具不支持批量 copy/rename、跨目录 move 或复杂事务回滚，这些交给 [Explorer](README.md)；
`c` 可以复制到任意路径。

### `a`：创建

`Create: ` prompt 只接受 `name` 或 `name/`：前者创建文件，后者创建目录。
`name` 按[单项前端](README.md#单项前端)的名称规则校验，不合规时报错。

父目录由当前项决定：

- 目录：在该目录内创建。
- 文件：在其父目录创建。
- `../` 或没有当前项：在当前目录创建。

目标已存在则拒绝。成功后刷新当前目录，并尝试定位新建项。

### `od`：删除

使用 `inputtype = "confirmation"` 的输入框，提示 `Permanently delete "<name>"?`，名称的 `/` 标识同
[Explorer 的删除确认](README.md#新建移动与删除)，仅接受大小写不敏感的 `y` / `yes` 确认。
没有当前项时 no-op；`../` 不可删除。
与 Explorer 不同，删除始终永久执行，不读取 `dot.context.explorer.trash`：文件直接删除，目录递归删除。
成功后刷新，并尽量停留在原行号附近。

### `c`：复制到路径

与 [Explorer](README.md#新建移动与删除) 无选区时的复制到路径一致：`Copy to: ` prompt 默认填入 source 旁的 `-copy` 路径，
以相对 cwd 的形式显示；输入的解析、补父目录与覆盖确认均遵循该规则。

| Source    | 默认名称       |
| --------- | -------------- |
| `a.ts`    | `a-copy.ts`    |
| `LICENSE` | `LICENSE-copy` |
| `foo/`    | `foo-copy`     |

没有当前项时 no-op；不允许复制 `../`。成功后刷新；副本位于当前目录时定位到它。

### `or`：同目录重命名

`Rename to: ` prompt 的默认值与名称规则见[单项前端](README.md#单项前端)。没有当前项时 no-op；不允许重命名 `../`。
目标始终位于 source 的父目录；与 Explorer 不同，目标已存在时直接拒绝，不询问覆盖。成功后刷新，并尝试定位新名称项。

### `oc`：路径复制菜单

菜单保留 `absolute / relative / filename`，弹窗配置为 `relative = "cursor", row = 1, col = 4`。
触发时焦点不在 result window 的，完成后恢复焦点。

### `oi`、`K`：文件详情

同 [Explorer 的 File Info](README.md#订阅与业务入口)，打开当前项的文件详情（权限、大小、时间等）；`../` 显示父目录的详情。

### `oa`：添加到 AI

读取当前项路径并调用 `era.fn.add_locations_to_ai`。

## 刷新与失败处理

动作全部经 `era.m.filetree.jobs` 提交 Rust Filetree Jobs，prompt 前从显示 Frame 捕获资源，
identity 校验与收尾遵循 [Filetree 文件 Job](../../ux/filetree/jobs.md)。create 与 rename 不 overwrite，
复制到路径按 Explorer 的规则先确认；rename 使用共用的 [editor buffer / LSP 同步](README.md#rename-与-bufferlsp-同步)。

成功后由 native publication 更新已加载目录；当前仍处于原目录时刷新，并尝试定位新项。
删除定位到原行号附近，避免上下文根行抢占 cursor fallback；期间存在更新的用户导航时保留该导航。
部分失败不能按首个成功 item 宣称整个动作成功。成功与失败的报告见[单项前端](README.md#单项前端)，失败以
`stl.reporter.error` 报告，不切换目录；未完成 Jobs 在退出时的取消和收尾遵循共用的[退出协议](README.md#退出协议)。

## 决策与成本

- Rename 只接受名称，避免把同目录操作隐式变成跨目录 move；跨目录复制由 `c` 按 Explorer 的规则完成。
- create 与 rename 的目标冲突直接报错，避免引入覆盖确认和目录覆盖语义；`c` 沿用 Explorer 的覆盖确认。
- 主结果不把整份 readdir 导出到 Lua 再导入另一个 Data；列宽和永久高亮也不按全目录维护。
- 目录 IO、过滤、投影和 metadata 格式化在 native worker；Lua 装饰成本随 viewport 行数增长。
  Filter/排序和结构变化仍可读取当前目录的全部候选，首开不是常数成本。
- Hide 保留 native buffer/Frame，重开先复用正文；恢复 watch 时的后台 reconciliation 另计。
