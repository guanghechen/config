# Session Navigation 设计

> 实现入口：`rust/ghc-tmux-status/src/session/`、`script/{focus,swap,leave-hidden}-session.sh`、
> `keymap/{prefix,alt}.tmux.conf`、`tmux.conf` hooks

本文定义 session 分组、virtual order、focus、swap、last session 与 close landing。渲染与 commit
contract 见 `statusline.md`。

## 1. 范围

- Rust：`session/group.rs` 计算 group 与 `ordered_group`，`session/list.rs` 负责 order
  normalization、focus 与 swap math，`session/item.rs` 定义 typed target 与 outcome；`runtime.rs`
  编排，`tmux.rs` 读取 navigation snapshot 并提交 CAS。Shell wrapper 与 hooks 见 §4、§5、§7。
- 目标：status02 的列表 index 与 numeric focus 同序；rename 不改变顺序；stale state 自动归一化；
  last session 复用 tmux per-client state。非目标：改变 group membership、原生重排 session、另维护
  last-session history、由 status widget 切换或重排 session。

## 2. Grouping

Current session 的名字决定唯一可见 group：

| Name                                          | Group                                              |
| --------------------------------------------- | -------------------------------------------------- |
| `_popup@*`                                    | popup                                              |
| `claude-<hex>`、`codex-<hex>`、`gemini-<hex>` | agent                                              |
| `G<digits>-*`                                 | 同号 numbered group                                |
| 其他                                          | default，排除 popup、agent 与所有 numbered session |

Rust 的 render、focus 与 swap 共用同一个 `ordered_group`。Session policy（`session-created[0]`）：
popup / agent 设 `status off` 与 `detach-on-destroy on`；其他 session 设 `status on`，其中
`G<digits>-` 另设 `detach-on-destroy off`，其余以 session 名重命名首个 window。

同一 rule 硬编码在以下位置，必须一起修改：`src/session/group.rs`；`tmux.conf` 的
`session-created[0]` 与 `client-session-changed[0]`；`script/load-theme.sh` 中
`session-created[40]` / `session-closed[40]` 的 listed gate；`script/leave-hidden-session.sh`；
`script/focus-session.sh` 的 shell fallback；`script/session-status.sh` 的 status01 列表。

## 3. Virtual order

```text
@GHC_SL_SESSION_ORDER     = $2<TAB>$7<TAB>$1...   # global session option，只存 session id
@GHC_SL_SESSION_ORDER_REV = 42                    # server option，CAS witness
@GHC_SL_SESSION_ORDER_OP  = <pid>:<unique>        # server option，本次提交的 operation token
```

Session id 在 server 生命周期内稳定，rename 不改变顺序。三个 option 都按显式 global / server
scope 读写，session-local 同名 option 无法 shadow。

每次读取都重新归一化：解析 tab 分隔的 id，丢弃不存在或重复的 id 并保留其余 id 的相对顺序，再把
缺失的 live session 按 numeric id（即创建顺序）追加。Session close、新建与残留值因此无需
migration。Swap 只交换当前 group 中两个 session 在 global order 中的位置，其他 group 的 id 保持
原 slot。

## 4. Focus

`ghc-tmux-status session focus <prev|next|index>`：

- `index` 是可见 ordered group 内的一基索引；`prev` / `next` 在 group 内 wrap。
- Target 不存在时显示 `No session at index <n>` 或 `No session to focus`，不切换；target 是
  current session 时 no-op；否则以 session id 执行 `switch-client`。
- `focus-session.sh`：`bin/ghc-tmux-status` 可执行时每次按键只启动一次 renderer，失败时只显示
  `Session focus failed`，输出一律丢弃以免 view mode。不可执行时走 shell fallback：同一 group
  rule，按 `list-sessions` 的名字顺序编号，以 session 名 `switch-client`，不读 virtual order。
- 顺序一致性：status02 的列表 index 与 numeric focus 一致。status01 的 `session-status.sh` 按名字
  编号，而 focus 与 swap 只要 renderer 可执行就走 virtual order，两者可能不一致（已知差异）。

## 5. Swap

`ghc-tmux-status session swap <prev|next>`：

- Group 多于一个 session 时与 focus 一样 wrap；只有一个时显示 `Already first session` /
  `Already last session`；current 不在可见 group 时显示 `Current session is not visible`。
- 新 order 由读到的旧值计算；order、递增后的 revision 与新 token 在同一个以 revision 为 guard 的
  queue 中提交。CAS conflict 时重新读取并计算，最多三次，超限显示
  `Session order changed concurrently; retry`，不覆盖新值。
- Client 侧 timeout、IO 或 parse error 时读回三个 option：都等于本次写入即 committed；order 与
  revision 仍是旧值即 pre-commit failure，命令失败；其余为 unknown，显示
  `Session swap outcome unknown; inspect session order`，不自动重试。
- Order 写入是 mutation 终点：随后在独立 child 中运行 `apply manual-apply`（10 s timeout），它失败
  时不 rollback、不报告 swap 失败，只显示 `Session order updated; status refresh pending`。Swap 不
  切换 session；persistence 失败时旧 order 保持有效。
- `swap-session.sh`：renderer 不可执行时显示 `Session swap unavailable`，失败时显示
  `Session swap failed`，输出一律丢弃。

## 6. Last session

- tmux 持有 per-client `client_last_session`；`prefix "` / `M-"` 执行 native `switch-client -l`，
  没有 last session 时由 tmux 报错。
- Statusline marker 是 per-client format `#{==:#{client_last_session},<name>}`，由 tmux 在绘制时
  求值；Rust 不读取 `client_last_session`。
- Marker 只出现在当前 group 可见的非 active item 上，active style 优先；last session 在其他 group
  时不显示；unnamed 与截断的名字不参与比较。

## 7. Close landing

`detach-on-destroy off` 让被关闭 session 的 client 落到最近活跃的剩余 session，常常是刚用过的
popup。`client-session-changed[0]` 只在 client 落到 popup / agent session 时启动
`leave-hidden-session.sh <client>`，它从 `list-clients` 读取该 client 自己的字段：只有没有 last
session（`switch-client` 会记录）且不是新 client（创建时间早于 `session_activity` 超过 2 s；attach
才是新 client）时，才把它切到最近活跃的可见 session；没有可见 session 时留在原处。显式 attach 或
切换到 popup / agent session 不受影响。

## 8. Key table

| Prefix key                              | Action                                                                      |
| --------------------------------------- | --------------------------------------------------------------------------- |
| `,` / `.`                               | focus prev / next                                                           |
| `!` `@` `#` `$` `%` `^` `&` `*` `(` `)` | focus index 1–10                                                            |
| `<` / `>`                               | swap prev / next                                                            |
| `"`                                     | `switch-client -l`                                                          |
| `N` / `?`                               | new / rename session；输入经 `@GHC_SESSION_NAME_INPUT` 中转，展开为空时拒绝 |

`keymap/alt.tmux.conf` 在 root table 绑定对应的 `M-` 键，只在 macOS 与 Windows 以外的系统加载。

## 9. 可见窗口

Statusline 只渲染当前 session 周围的 bounded window（`statusline.md` §4.1），index 仍是 group 内
的全局位置：数字键可能指向未显示的 item，group 中第 10 个之后的 session 只能经 prev / next 到达。

## 10. 验证

`tests/session/` 覆盖 wrapper 隔离、swap（CAS、timeout 后 reconcile、并发、render failure）、
focus、close landing 与 prompt；`src/session/list.rs` 的 unit tests 覆盖 normalization、focus /
swap math 与其他 group 的 interleaved slot；`tests/render/session_names.rs` 覆盖 unnamed session
的渲染与导航。
