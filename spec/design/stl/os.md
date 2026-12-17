# stl.os 系统边界

`stl.os` 统一管理业务 filepath 与 OS path 的转换，以及 filesystem 调用。

## 设计目标

1. 业务层统一使用 slash path（`/` 分隔）。
2. 仅在系统调用前临时转换为 `os path`。
3. 为 remote filesystem 预留 adapter 扩展点，不污染业务层。

## 模块结构

| 模块          | 职责                                                             |
| :------------ | :--------------------------------------------------------------- |
| `stl.os.path` | 提供 canonical path 的 Lua runtime wrapper                       |
| `stl.os.fs`   | 文件系统 facade（`stat/rename/delete/scandir` 等）+ adapter 机制 |
| `stl.os`      | 聚合入口（`stl.os.path`、`stl.os.fs`）                           |

实现约束：

1. 无状态的 slash-only lexical operation 使用 `yoz.canonical_path`。
2. `relative` 使用与 Neovim startup CWD snapshot 同步的 `yoz.canonical_path`。
3. `yoz.canonical_path.from_os_path` 委托既有 canonical normalization；`to_os_path` 只转换 separator，不重复 normalize；两者不重新定义 canonical operation contract。
4. `stl.os.path` 不依赖 `dot.path`。
5. Lua-facing `yoz.path.set_cwd` 与 `yoz.canonical_path.set_cwd` 共用一个 binding 写入路径，同步更新两份 native CWD state；canonical state 同时缓存有、无 trailing separator 的表示。
6. `ark.bootstrap` 在 workspace 选择结束后，以 Neovim effective CWD 一次性初始化 native cache；运行期 CWD 变更不在当前契约内。
7. `yoz.path.mkdirs` 的相对路径按进程当前目录解析，与 `:cd` 保持一致，不用 native CWD cache。

## 路径语义约束

1. `filepath`：业务层路径，始终使用 `/`。
2. `os_path`：系统调用路径，分隔符由 `stl.env.PATH_SEP` 决定。
3. `URI-like` 名称（例如 `diffview://null`）不参与路径转换。
4. 本地 adapter（`stl.os.fs` 默认实现）不接受 `URI-like` 输入：`exists`、`is_dir` 返回 `false`，其余操作返回 `bad_scheme`。

## 适用前提与非目标

当前个人配置采用以下路径前提，不为超出范围的路径增加兼容逻辑：

1. Windows repo 不位于 drive root（例如 `C:\`）；repo 和 workspace 路径至少包含一个非 root component。
2. 假定文件名和目录名均不含字面反斜杠（`\`）。此约定也适用于 POSIX 文件系统和 Git 相对路径，不为这类名称增加兼容逻辑或专项测试。
   Windows `os_path` 中的 `\` 是目录分隔符，进入业务层时统一转换为 `/`。
3. Windows 下不混用仅大小写不同的文件或目录名；lexical path identity 和 descendant comparison 保持 case-sensitive。
4. 假定 `runtimepath` 条目（含 plugin 安装目录）不含 glob 元字符（如 `[`、`{`、`*`、`?`）或逗号：Neovim 以逗号分隔
   runtimepath，并把条目作为 glob pattern 查找 runtime 文件。不为这类路径增加兼容逻辑或专项测试。
5. 假定 `:source`、`:cd`、`:lcd`、`:tcd`、`chdir()` 与 `nvim_set_current_dir()` 的路径不含 `$NAME` 形式的环境变量
   引用：它们在内部展开环境变量，`magic` 与 `fnameescape()` 都无法传入这类字面路径。不为这类路径增加兼容逻辑或专项测试。

## stl.os.path API

| API                          | 说明                      |
| :--------------------------- | :------------------------ |
| `normalize(filepath, keep?)` | 归一化为 slash path       |
| `join(from, to)`             | 以 slash 语义拼接路径     |
| `relative(from, to)`         | 以 slash 语义计算相对路径 |
| `resolve(cwd, to)`           | 以 slash 语义解析绝对路径 |
| `dirname(filepath)`          | 以 slash 语义获取父目录   |

## stl.os.fs API

| API                            | 说明                               |
| :----------------------------- | :--------------------------------- |
| `stat(filepath)`               | 获取文件信息                       |
| `exists(filepath)`             | 判断路径是否存在                   |
| `is_dir(filepath)`             | 判断是否目录                       |
| `mkdir_p(dirpath)`             | 递归创建目录                       |
| `rename(source, target)`       | 重命名/移动                        |
| `delete(filepath, recursive?)` | 删除文件/目录                      |
| `scandir(dirpath)`             | 列举目录项                         |
| `set_adapter(adapter)`         | 设置 FS adapter（remote 扩展入口） |
| `get_adapter()`                | 获取当前 adapter                   |
| `reset_adapter()`              | 回退到本地 adapter                 |

## Adapter 约束

`stl.os.fs` adapter 必须完整实现 `stat`、`exists`、`is_dir`、`mkdir_p`、`rename`、`delete` 与 `scandir`；
缺少任一方法时，`set_adapter` 直接报错。Remote 扩展通过同一接口接入，业务调用方式保持不变。

## 使用规范

1. 通用 Lua 业务模块使用 `filepath`，通过公共 API 拼接路径。`dot` 及其上层使用 `dot.path.join()`，`stl` 使用 `stl.os.path.join()`。
2. 通用 Lua 文件读写通过 `stl.os.fs`，或在调用前用 `yoz.canonical_path.to_os_path`。
3. 禁止在业务层散落私有 `to_os_filepath` 实现。
4. 文件名可以包含空格、`#`、`%`、`$` 等字符。会展开文件名的 Ex 命令（`:edit`、`:tabnew`、`:write` 等）以结构化
   `vim.cmd` 传入绝对路径，并设置 `magic = { file = false }` 关闭展开。`:edit` 等命令仍按参数开头解析 `+cmd` 与
   `++opt`：相对路径先经 `vim.fs.abspath(path, { plain = true })` 转换（不展开 `~`），避免 `+page.svelte`
   被当作 `+cmd`；需要 `++opt` 时写在同一参数开头。`vim.fn.fnameescape()` 在 Windows 上不转义 `$`，只用于
   模拟用户输入命令行。文件系统调用和路径拼接始终使用原始路径。

Filetree/Explorer 使用 [Filetree 的路径与资源契约](../ux/filetree/README.md#资源记录与路径)：Lua 通过
`ux.filetree.path` 处理路径，文件操作提交 native Jobs，OS 路径转换与 identity 校验在 Rust 边界完成。
这条资源句柄路径不要求再经 `stl.os.fs` 转发。
