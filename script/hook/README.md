# 敏感路径误操作检查与等待提示

两道 `BeforeTool` hooks 减少直接操作敏感路径的失误，progress hook 让 tmux 标出等待用户的 pane。
需要强制隔离时，应使用执行环境的文件权限或沙箱。

| 入口                     | 检查范围                                                                                                                       |
| ------------------------ | ------------------------------------------------------------------------------------------------------------------------------ |
| `pre-tool-use.mjs`       | `read_file`、`write_file`、`replace` 的 `file_path`，`read_many_files` 的 `include`，`list_directory`、`glob`、`grep_search` 的 `dir_path` |
| `pre-bash-sensitive.mjs` | `run_shell_command` 单条简单命令中明确的文件输入，相对路径按 `dir_path` 解析                                                   |

## 保护范围

规则集中在 [util.mjs](../util.mjs)，与 Codex 相同，并补充 Claude permissions 拒绝的凭据文件；路径先规范化，
再解析现存符号链接，仅查询元数据。

- `.env`、`.env.*`，精确豁免 `.env.example`、`.env.sample`、`.env.template`；`.envrc`。
- `auth.json`、`.git-credentials`、`.npmrc`、`credentials.toml`、`.credentials.json`、`*.http_request`、`*.http_response`。
- `.ssh`、`.credentials` 及目录内容，`.cargo/credentials`、`gh/hosts.yml`、`local/config.fish`、`local/config.ps1`、`local/env.*`。

命中时返回 `decision: "deny"`：`reason` 作为工具错误交给模型，`systemMessage` 显示给用户；输入无法解析时同样拒绝。
放行时不输出任何内容：Gemini CLI 在 stdout 为空时会解析 stderr，成功路径必须保持 stderr 为空。

`settings.json` 中的注册命令在 node 失败时向 stderr 写出原因并 exit 2：Gemini CLI 只把 exit 2 的文本转为 deny，
其他非零退出码只告警，没有输出时不作判定，两者都会照常执行工具。Hook 超时同样放行。

`read_many_files` 的 glob 按字面检查，命名敏感文件的 pattern 仍会命中；`glob`、`grep_search` 只检查搜索根目录，
不检查其遍历到的每个文件。

## Shell 的有限范围

`bash-policy.mjs` 与 `shell-words.mjs` 与 Codex 相同：只检查一条简单命令中 `cat`、`head`、`tail` 的文件参数、
输入重定向，以及 `curl` 的上传、`@文件` 正文和本地 URL。命令链、管道、heredoc、通配符或动态展开时整段跳过；
这些情况允许继续执行，不代表已确认安全。

## 等待提示

`progress.mjs` 以 OSC 9;4 paused progress 报告等待，tmux 记录为 `pane_pb_state`，与 Codex、Claude hooks 相同。

| 事件                               | 状态                 |
| ---------------------------------- | -------------------- |
| `Notification`（`ToolPermission`） | 进入等待批准         |
| `BeforeTool` / `AfterTool`（`ask_user`） | 提问计数加一 / 减一  |
| `BeforeModel`                      | 清除等待批准         |
| `BeforeAgent` / `AfterAgent`       | 开始 / 结束 turn     |
| `SessionStart` / `SessionEnd`      | 重置 / 结束会话      |

Gemini CLI 的 hook 输入不含 turn 或工具调用标识，也没有 interrupt hook：中断时的等待保留到下一次 prompt 或会话
边界。状态存放在临时目录的 `gemini-progress/`，使用 Node.js 24 的内置 `node:sqlite`，一个 transaction 覆盖
状态更新与终端输出。更新失败时 hook 仍正常退出，原因追加到 `gemini-progress/error.log`。
`hooksConfig.notifications` 关闭，避免每次 model 请求都闪现 hook 执行提示。

## 测试与维护

在 Gemini 配置目录运行：

```sh
node --test script/hook/sensitive.spec.mjs script/hook/progress.spec.mjs
```

测试使用虚构文件，`ps` 由测试替身指向 fixture 文件，不写入真实终端；progress 测试同时核对 `settings.json`
中的注册与 hook 处理的事件一致，sensitive 测试以 `bash -c` 运行注册命令，核对 hook 无法运行时调用被阻止。
Hook 命令通过 `$GEMINI_CONFIG_DIR` 定位脚本。

Google Search 与 URL context 工具由 [policies/kit-copilot.toml](../../policies/kit-copilot.toml) 的全局 deny
移除：kit-copilot 经 Copilot Chat Completions 提供 Gemini，不支持这两类 grounding。
