# Notepad 设计

`era.m.notepad` 提供 Markdown 便签、浮动编辑窗口和 nvimbar 导航。
每个 workspace 有一份便签，存放在该 workspace 数据目录的 `notepad/` 下。

## 模块边界

| 模块                                      | 职责                                       |
| ----------------------------------------- | ------------------------------------------ |
| `lua/era/m/notepad/state.lua`             | Workspace 的 Store、名称索引与当前便签通知 |
| `lua/era/m/notepad/store.lua`             | Markdown 文件与 metadata 存储              |
| `lua/era/m/notepad/view.lua`              | 编辑 buffer、浮窗、内容同步与 nvimbar 组装 |
| `lua/era/m/notepad/action.lua`            | 用户命令、picker、输入与确认交互           |
| `lua/era/m/nvimbar/component/notepad.lua` | 便签列表与新增按钮                         |
| `lua/era/m/notepad/types.lua`             | Item 与持久化数据类型                      |

## 存储与数据

`state.store()` 首次调用时在 `dot.path.locate_workspace_filepath("notepad")` 创建 Store，之后复用同一个实例。
该目录即 `<state>/guanghechen/workspaces/<名称>@<路径 md5>/notepad/`，git 仓库的 `workspace.json` 也在这个
按 workspace 区分的目录中，见 [Context](../dot/context.md)。Workspace 是启动时的 git 根，不在仓库中时为 cwd，
按路径区分：不同路径（包括同一仓库的各个 git worktree）各有一份便签，目录改名或移动后不沿用旧便签。

Store 持有：

- `items`：按 UUID 索引的便签；metadata 为 `uuid/name`，内容状态为 `content/original`，未加载内容可为 nil。
- `orders` 与 `active_uuid`：显示顺序及当前便签。
- `name_to_uuid`：名称索引。
- `note_uuid_history` 与 `history_index`：导航历史。

Store 提供 load/list/retrieve、create/update/rename/remove、activation、history 与 flush。
创建同名便签返回已有项；rename 拒绝名称冲突；remove 拒绝删除最后一项。空白名称使用默认名称 `Note`。
按文件判断同名：名称经 filesystem-safe 转换后相同，或文件系统不区分大小写，指向同一文件即为同一便签；
创建遇到索引外的同名文件时收编其内容，rename 拒绝写到其他便签或索引外的文件上。
rename 与 remove 先移动或删除便签文件，失败时报告错误并保持索引不变。

`state.focus_note(uuid)` 更新 Store 的 active UUID，并通过 `o_activated_uuid` 通知消费者。

## 持久化

- 便签写为 `.md`，名称先转换为 filesystem-safe filename；`.__notepad__` 保存 metadata。
- 使用 3000 ms debounce；`store:flush()` 强制落盘，退出 Neovim 时 flush 已创建的 Store。
  编辑只改内存，flush 原子写入未保存的便签和有变化的 metadata，没有改动时不写盘；
  metadata 缺失或损坏时从目录中的 `.md` 重建索引，不覆盖已有便签。

Action 将保存、创建、重命名与删除分派到 view/store，输入与确认使用 UI prompt，结果由 `stl.reporter` 报告。

## View 与 nvimbar

`era.m.notepad.View` 管理居中浮窗（标题 ` Notepad `），按最小/最大尺寸限制和 theme winblend 布局。
编辑 buffer 为 unlisted、`nofile`、`bufhidden = "hide"`、可修改且关闭 swapfile。
默认 Notepad filetype 注册到 Markdown parser。

`TextChanged`、`TextChangedI`、`TextChangedP` 将内容同步到 Store，并避免同步重入。
View 订阅 active UUID 变化，更新编辑内容和 winbar。

Nvimbar 使用 `dot.G` click callbacks；名称超过 20 字节时截为前 17 字节加 `...`，当前项带序号，其余项带与当前项的
距离角标（如 `₂₊`），另有分隔符与新增按钮。
空间允许时居中显示当前项，溢出时显示左右导航箭头与隐藏数量。

## 命令与快捷键

命令定义位于 `dot.command.definitions.notepad`，由 `era.m.notepad.action` 执行。
映射为 buffer-local；按键、模式与 aliases 以 `view.lua` 为准。
