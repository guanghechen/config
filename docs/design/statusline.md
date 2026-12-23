# Statusline 设计

> 实现入口：`rust/ghc-tmux-status`、`script/load-theme.sh`、`script/status-scheduler.sh`

本文定义 tmux statusline 的 lifecycle、render、state indicator、scheduler 与失败边界。Session
分组、顺序、focus 与 last session 见 `session-navigation.md`；性能决策与测量见
`statusline-performance.md`。

## 1. 概览

### 1.1 目标与非目标

- 目标：Rust renderer 持有 `status02` 的布局、渲染与提交，tmux 仍是事件源、持久状态所有者与
  最终绘制器；多 client、并发 hook、reload 与 worker failure 下最终收敛；metric sampling 与
  1 Hz redraw 解耦；任何失败都退回可用的 `status01`。
- 非目标：daemon、dynamic plugin loading、接管 native window list，以及让 widget、domain module
  或 metric provider 直接读写 tmux。

### 1.2 核心决策

| 决策             | 选择                                           | 原因                                           |
| ---------------- | ---------------------------------------------- | ---------------------------------------------- |
| `status02` owner | Rust CLI                                       | 状态与失败边界集中在可测试代码中               |
| 最终绘制         | tmux format                                    | 保留 native window list 与 tmux rendering      |
| 进程模型         | process-per-event                              | daemon 的收益不足以覆盖其生命周期复杂度        |
| 持久状态         | tmux options                                   | 无额外服务，可直接观察                         |
| layout state     | session-scoped                                 | 每个 session 独立持有 rows、lengths 与 formats |
| metrics          | scheduler-owned samples                        | render 不触发外部 IO                           |
| state indicator  | tmux 绘制时求值；session 用 sampled membership | 状态变化不触发 render 或 commit                |
| commit           | guarded delta plan                             | 减少 IPC，拒绝 stale writer                    |
| fallback         | `status01`                                     | renderer 或 scheduler 不可用时状态栏仍可用     |
| theme            | `@GHC_*` options                               | renderer 不硬编码 palette 与 symbol            |

### 1.3 数据流与模块

数据流：tmux hook / driver tick → guarded snapshot + render-revision claim → group + virtual
order → per-session layout → widget render + composition → delta commit plan → guarded mutation
（+ folded refresh）。

| Module                                  | 职责                                                                             |
| --------------------------------------- | -------------------------------------------------------------------------------- |
| `main` / `cli` / `runtime`              | 解析命令；编排 snapshot、render、scheduler task 与 commit，不持有 domain 规则    |
| `tmux`                                  | 唯一的 tmux 读写入口：subprocess、输出 framing、guards 与 mutation               |
| `layout` / `session`                    | rows 与 per-session layout；分组、virtual order、focus 与 swap 的 pure logic     |
| `widget` / `composer` / `status_length` | 纯函数 fragment 与 width shadow；组合、metric guard、render key 与 length        |
| `commit`                                | idempotent tmux command plan 与 quoting                                          |
| `scheduler` / `metric`                  | task state、due 与 claim plan；macOS sampling、sample state、freshness 与 health |
| `process`                               | bounded subprocess：timeout、capture limit、watchdog 与 process-group reap       |
| `introspect` / `observability`          | 只读诊断与 opt-in trace                                                          |

### 1.4 状态所有权

| State                                                | Scope              | Writer                                                                            |
| ---------------------------------------------------- | ------------------ | --------------------------------------------------------------------------------- |
| `@GHC_SL_MODE`                                       | global             | loader（归一化；fence 失败时改写）、`toggle-status.sh`                            |
| `@GHC_SL_ROWS`                                       | global             | 用户（`toggle-rows.sh`）                                                          |
| `@GHC_SL_SCHED_GEN`                                  | server             | loader                                                                            |
| `@GHC_SL_SCHED_ACTIVE`                               | server             | loader（fence、CAS 激活）；driver（异常退出时 fence）                             |
| `@GHC_SL_RENDER_REV`                                 | server             | loader（fence）；每次 status02 apply（claim）                                     |
| task state、metric 值与 health                       | server / global    | guarded Rust scheduler commit；loader 只为空值写 placeholder                      |
| `@GHC_SL_SESSION_STATES`                             | server             | lock owner 的 publication 及其 TTL clear；loader fence                            |
| lock 文件、`@GHC_SL_LOCK_RECOVERY_OWNER`             | `$TMPDIR` / server | driver                                                                            |
| session render state（§3.4）                         | session            | guarded Rust commit；loader 在 fence 之后清除                                     |
| session-local `status`                               | session            | 见 §2.4                                                                           |
| global status options 与 fallback cache              | global             | Rust commit（status02）；loader 与 `theme/status0{1,2}.tmux.conf`（加载时）       |
| global `status-format`、`@GHC_SL_LAYOUT`             | global             | loader 清除                                                                       |
| `@GHC_SL_SESSION_ORDER{,_REV,_OP}`                   | global / server    | `session swap`                                                                    |
| palette                                              | global             | `theme/scheme/*.tmux.conf`（经 `local/theme.tmux.conf` 选定）                     |
| symbols 与 indicator formats                         | global             | `variable.tmux.conf`、`theme/general.tmux.conf`                                   |
| `[40]` renderer hooks；`[0]` policy 与 landing hooks | global             | loader；`tmux.conf`                                                               |
| `bin/ghc-tmux-status` 与 build receipt               | file               | `script/build.mjs`                                                                |

## 2. Lifecycle

### 2.1 Mode

`01` / `11` 是纯 format 的 `status01`，`02` / `12` 是 Rust-owned `status02`；十位 `0` 为 top，
`1` 为 bottom。归一化：空值 → `02`；legacy `03`/`04`/`13`/`14` → `01`/`02`/`11`/`12`；其他值 →
`01`。`prefix F11` / `S-F11` 循环切换 mode 后重跑 loader；`prefix F9` / `S-F9` 在 `2`、`auto`、
`1` 之间循环 `@GHC_SL_ROWS`，随后执行一次 `apply manual-apply`。

### 2.2 Reload

`script/load-theme.sh` 是 lifecycle 的唯一 writer，每次 reload 依次：

1. 归一化并写回 `@GHC_SL_MODE`；删除全部 `[40]` renderer hooks。
2. Fence（一个 queue，失败时重试一次）：`ACTIVE=0`、rotate `GEN`、`RENDER_REV=fenced:<gen>`、
   清空 `@GHC_SL_SESSION_STATES`。
3. `status-scheduler.sh --recover` 回收 stale driver lock。
4. 清除 global `status-format`、`@GHC_SL_LAYOUT` 与各 session 的 render state；仅当目标不是
   status02 时把 `status 2` 改回 `on`（status02 保留两行，避免 pane 高度往返）。
5. 加载 `status01`；或在一个 queue 中 source `theme/status02.tmux.conf` 并注册 gated hooks。
6. Bootstrap `ghc-tmux-status apply theme-loaded <gen>`，再为空的 metric options 写 placeholder。
7. CAS 激活：`GEN`、`ACTIVE=0` 与 mode 都未变时置 `ACTIVE=1`，否则视为已被取代并退出。
8. 加载 pane status、`local/theme.tmux.conf` 与 `theme/general.tmux.conf`，最后
   `refresh-client -S`。

Hooks 在激活前注册，但 standard apply 的 snapshot guard 要求 `ACTIVE=1`，激活前全部 skip。
Bootstrap 只在 `ACTIVE=0` 且 `GEN` 等于本 loader 写入的值时提交；它失败而 `GEN` 已被更新的
loader 改写时，本 loader 直接退出，以免 fallback 撤销新 owner。`theme/status02.tmux.conf` 只是
bootstrap 前的占位：driver 的 `#()` 只存在于 Rust 写入的 global `status-left` 与 narrow session
的 `status-format[0]`（`src/config.rs`）。

### 2.3 Hooks 与 gates

| Hook                                                | Event                                      | Gate                                    |
| --------------------------------------------------- | ------------------------------------------ | --------------------------------------- |
| `client-attached[40]`、`client-session-changed[40]` | 依次为 `client-resized`、`session-changed` | session 非 `off`，或 width gate         |
| `client-detached[40]`、`client-resized[40]`         | `client-resized`                           | width gate：`@GHC_SL_ROWS` 非空且非 `2` |
| `session-created[40]`、`session-closed[40]`         | 同名 event                                 | session 名不属于 popup / agent          |
| `session-renamed[40]`                               | `session-renamed`                          | 无：rename 可能改变 group               |

- Gate 以 `if -F` 在 server 内求值，不满足时不启动进程，并镜像 renderer 的读取：固定两行 layout
  不写依赖宽度的 state，popup / agent 是从不进入列表的 `status off` 分组。Renderer 新增依赖宽度
  的写入时必须同步放宽 gate。Render 不读 window 状态，因此不注册 `session-window-changed`；较早
  的 tmux 不保证 attach 同时触发 `client-session-changed`，因此保留 `client-attached`。
- 命令为 `run-shell -b '<renderer> apply <event> >/dev/null 2>&1 || true'`：输出或非零退出会让
  tmux 进入 view mode，因此全部隔离，由下一次 event 重试。`tmux.conf` 的 `[0]` hooks（session
  policy、close landing，见 `session-navigation.md` §2、§7）先于 renderer hooks 执行。

### 2.4 Session-local `status`

- Session policy（`session-created[0]`）：popup / agent 为 `off`，其他为 `on`。
- 用户 toggle（`prefix F10`、`M-F10`）：`off` 时设为 `on` 并执行 `apply manual-apply`，其他值
  （含 `2`）设为 `off`。
- Rust commit：只写 `on` / `2`；执行时目标的 effective `status` 为 `off`（local 或继承）则跳过。
- Loader：目标非 status02 时 `2` → `on`；加载 status01 时把非 `off` 的当前 session 设为 `on`。

因此 loader 与 renderer 从不改写 `off`。

### 2.5 Fallback

- Per reload（`@GHC_SL_MODE` 保持 `02` / `12`，下一次 reload 重新尝试 status02）：renderer 或
  driver 不可执行时加载 `status01` 并提示 build 命令；server 尚无 session 时加载 `status01`，并
  注册 `session-created[40]` 在首个 session 创建后重跑 loader；bootstrap 或激活失败时再次
  fence、清除 render state 并加载 `status01`。
- Persistent：fence 两次都失败时 loader 把 `@GHC_SL_MODE` 写为 `01` / `11`，此后的 reload 都
  加载 `status01`，直到用户切换 mode。
- Runtime：renderer 异常退出时 driver fence 它观察到的 generation（§5.3）。直到下一次 reload，
  status02 保持最后提交的 cache：hooks 与 heartbeat skip，metrics 停止，session markers 隐藏，
  terminal title 使用 live aggregation。这是有意的 crash-loop guard
  （`tests/scheduler/driver_fault.rs`）。

### 2.6 部署

- Scripts 只执行 gitignored 的 `bin/ghc-tmux-status`，唯一 writer 是 `node script/build.mjs`：
  `cargo build --release --locked` 后 staging（darwin 上 ad-hoc codesign）；staged binary 必须能
  运行 `help` 且首行以 `ghc-tmux-status` 开头，crate inputs（`target/` 除外）的 fingerprint 在
  build 前后一致；receipt `bin/ghc-tmux-status.build.json` 记录 artifact SHA-256、fingerprint 与
  toolchain。
- 内容变化或 `--force` 时以同目录 temp + rename 替换，运行中的进程保留旧 inode；Windows 拒绝替换
  运行中的 exe 时先把它移开，由之后的部署删除。部署不 reload tmux，cache 在下一次 lifecycle
  event、heartbeat 或 reload 时重新渲染。Loader 只检查可执行：CLI、env transport 或 option
  ownership 不兼容变化后必须重新部署，旧 renderer 失败时按 §2.5 fallback，语义不匹配但未失败的
  情况不会被检测。

## 3. Render

### 3.1 Snapshot 与 reconcile

一次 apply 在同一个 guarded queue 中先写入 render revision（§3.5），再读取 immutable snapshot：
invoking client 的 width、session id / name 与 host；每个 session 的 id、name、effective `status`、
layout key、lengths、row formats、render key 与四个 cache witness；attached clients 的
`(session_id, client_width)`；15 个按显式 global / server scope 读取的 render options
（`@GHC_SL_ROWS` 只读 global）。Last session、bell、window 与 sampled state 不进入 snapshot。

- effective `status=off` 的 session 跳过；invoking session 为 `off` 只排除它自己。
- detached session 不写入，等待 attach / resize event。
- rows 取最窄的 attached width，lengths 取最宽的：窄 client 布局可用，宽 client 内容不被裁小。
- 没有可 reconcile 的 session 时，plan 只把 `status-interval` 复位为 20。

### 3.2 Rows

`@GHC_SL_ROWS`：unset 或空 → 两行；`1` → 一行；`2` → 两行；`auto` 与其他值 → heuristic，即该
session 的 group 只有一个 session 或 width ≥ 200 时一行，否则两行。

| Layout | Rows | `status` | Key             | Row formats                                                  |
| ------ | ---: | -------- | --------------- | ------------------------------------------------------------ |
| wide   |    1 | `on`     | `{mode}:wide`   | 删除 local override，使用 global（tmux 默认）`status-format` |
| narrow |    2 | `2`      | `{mode}:narrow` | local `status-format[0]` 与 `[1]`                            |

### 3.3 Composition、宽度预算与 lengths

- `LEFT` = host + session list：wide 的 `status-left`，narrow row 0 左侧；
- `RIGHT` = prefix + zoom / window id + metrics：wide 的 `status-right`；
- `SESSION_FORMAT` = prefix + metrics：narrow row 0 右侧；
- `CURRENT_FORMAT` = prefix（左）+ native window list + zoom / window id（右）：narrow row 1。
  四者均为 `@GHC_SL_STATUS02_*` option。

Metric 显示顺序为 network → CPU → memory → duration → date → time，宽度不足时依次隐藏 duration →
date → memory → CPU → network；time 始终保留，最后与 wide row 的 window list 溢出一样交给 tmux
截断。Metric 值引用 sampler-owned options；duration 引用 `@GHC_SESSION_DURATION_FMT`，由 tmux 按
`@GHC_NOW_FMT` 与 `session_created` 在每次 redraw 计算；Windows 的 strftime 不支持 `%s`，
`@GHC_NOW_FMT` 在那里由标准占位符推算。非 macOS 平台不渲染 network、CPU 与 memory pill。

| 项                    | 规则（列）                                                                                          |
| --------------------- | --------------------------------------------------------------------------------------------------- |
| item shadow           | 每个 session item 的 `literal_text` 保留一个 state slot（2 列）                                     |
| metric threshold      | `base + Σ width(rank ≥ 本 metric)`；`base` = LEFT shadow + prefix shadow                            |
| state extra           | 可见 session 命中 `\|3$id\|` 加 4、`\|2$id\|` 加 2；`ACTIVE≠1` 时为 0                               |
| metric guard          | `< threshold` 隐藏；`≥ threshold + 4 × visible` 直接显示；其间需 `client_width − extra ≥ threshold` |
| `status-left-length`  | `min(max(64, shadow + 4 × group sessions + 2), max(width, 64))`                                     |
| `status-right-length` | `min(max(84, shadow + 2), max(width, 84))`                                                          |

- Guard 只计可见 session，只返回 boolean，metric body 保持原 conditional depth，不改变 time 与
  percent expansion；guard 在每个 metric 中重复，因此只匹配 count token，不随 state 组合变长。
- `status-left-length` 的 `4 × group sessions` 是另外两个 state slot 的静态上界；`width` 是该
  session 最宽的 attached width。只有 one-row 的 `status-format` 按 length 裁剪，因此 narrow
  session 不写 length。
- Width shadow 与 rich text 出自同一 widget 定义；conditional pill 用 pessimistic shadow，
  over-reserve 可接受，underestimate 会造成裁切。

### 3.4 Session render state 与 cache

Renderer-owned session state：四个 cache、`@GHC_SL_RENDER_KEY`、`@GHC_SL_LAYOUT`、
`status-left-length`、`status-right-length` 与 `status-format[]`。Renderer 另写 session-local
`status`（`on` / `2`），它的 writers 见 §2.4。

- 每个 cache value 以 26 bytes 的 witness `#{?0,<render key>,}` 开头，绘制为空；snapshot 只读
  witness，非 ASCII 或伪造的值读作缺失并触发修复。Render key 是四个 cache value 的 FNV-1a 64
  （带长度 framing 与版本前缀），`@GHC_SL_RENDER_KEY` = `<layout key>:<render key>`。
- Settled：layout key、`status`、render key、四个 witness 与 row formats 全部匹配。Settled
  session 只可能提交 length drift，其他任何 drift 都提交完整 bundle。
- Global caches 以空 group 渲染（不含 session list），只是尚未 reconcile 的 session 的 fallback。
- tmux 以 8 KiB buffer 做 time expansion，超出时整段 format 渲染为空。含 strftime 的 `RIGHT` 与
  `SESSION_FORMAT` 因此必须小于 8 KiB（`tests/render/status_width.rs` 断言）：duration 公式只
  引用不内联，guard 不随 state 组合变长。`LEFT` 不含 `%`（名字中的 `%` 以 `#{a:37}` 输出），
  其 session list 的 rich text 上限为 10 KiB。

### 3.5 Guarded commit

- 每次 apply 在 snapshot queue 中写入唯一的 `@GHC_SL_RENDER_REV`；每个 commit chunk 同时检查
  revision 与 lifecycle guards，最后 claim 的 apply 胜出，stale writer 只得到 skipped。
- Lifecycle guards：standard 为 `ACTIVE=1` 与 snapshot 读到的 `GEN`；bootstrap 为 `ACTIVE=0`
  与 loader 的 `GEN`（revision 被抢时最多重试三次）；scheduler 为 `ACTIVE=1`、`GEN` 与 claimed
  task state，并受 task deadline 约束。
- Global options 只在变化时写入；settled state 的 plan 为空，commit 直接返回（revision claim 已
  写入）。Plan 按 8 KiB 分 chunk：两层 `if-shell` quoting 后仍低于 tmux 约 16 KiB 的 command 上限。
- Standard / bootstrap：chunk 失败后在相同 guards 下逐命令重试（命令均 idempotent）；最终 chunk
  以 `#{!=:#{client_name},}` 为条件折叠 `refresh-client -S`，该 chunk 失败时另发一次
  best-effort guarded refresh。
- Scheduler：ambiguous mutation 不重试，也不 refresh：committed `set` 已重绘所有 client，而
  `refresh-client` 会让 tmux SIGTERM 并重启 driver 所在的 `#()` job。

## 4. Session list 与 state indicator

### 4.1 Session list

Group、virtual order、index、focus 与 last session 的语义见 `session-navigation.md`。

- 渲染当前 session 所在 group 的 ordered list，index 是 group 内的全局位置；rich text 超过
  10 KiB 时只渲染当前 session 周围的窗口，两端以 `…` 表示 overflow。
- Item 以 `@GHC_SEP_ARROW_RIGHT` 相接。Active style 烘焙进所属 session 的 cache，优先于
  last-session style；last-session marker 是 per-client 的 `#{==:#{client_last_session},<name>}`，
  由 tmux 在绘制时求值，unnamed 与截断的名字不参与。
- 名字按 96 bytes 的 format-expanded 预算截断并以 `…` 结尾，`#`、`}`、`%` 按字面量输出。空名
  显示为 `@GHC_SYM_SESSION_UNNAMED` + session id（status01 pill 同规则）；snapshot 以
  `session_id` 而非名字判定 current session 是否解析成功，因此空名 session 照常渲染。

### 4.2 State 定义

Window 与 session 显示其 panes 状态的去重集合。Liveness 各条件的原因见
`variable.tmux.conf` 中 `@GHC_PANE_PROGRESS_LIVE_FMT` 的注释；设置 `default-command`
（Windows）时每个 pane 都带启动命令，`live` 退化为 `!pane_dead`。

```text
live(p)       = !pane_dead(p) && (pane_start_command(p) != ""
                   || pane_current_command(p) = claude
                   || pane_title(p) ~ "π - *" && pane_current_command(p) ∈ {pi, node}
                   || pane_pb_state(p) = paused && pane_current_command(p) = codex)
waiting(p)    = pane_pb_state(p) = paused && live(p)
running(p)    = !pane_dead(p) && pane_title(p) 以 ⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏ 之一开头
                || pane_pb_state(p) = indeterminate && live(p)
background(p) = pane_pb_state(p) = normal && pane_pb_progress(p) = 0 && live(p)
X(w)          = ∃p ∈ w: X(p),  X ∈ {waiting, running}
bell(w)       = window_bell_flag(w) && !waiting(w) && !running(w)
background(w) = ∃p ∈ w: background(p) && !window_bell_flag(w) && !waiting(w) && !running(w)
X(s)          = ∃w ∈ s: X(w),  X ∈ {waiting, running, bell}
background(s) = ∃w ∈ s: background(w) && !waiting(s) && !running(s) && !bell(s)
```

tmux 只按 window 记录 bell，因此 bell 只在所在 window 没有 waiting 或 running pane 时计入，session
的 bell 与 window list 中显示 bell 的 window 一致。Background 表示 agent 只在等后台工作（shell、
monitor、定时唤醒）把它唤醒，是最低优先级的状态：window 内有 running、waiting 或 bell 时不计入，
session 内有任一其他状态时也不计入，因此它从不与其他状态并存，不改变 state count 与宽度上限。
Hook 以停在 0% 的确定进度表示 background；其他程序上报的真实进度只在恰好为 0% 时（通常是首次
更新之前）被误判。

### 4.3 显示面

| Surface        | 来源                                                      | 显示                                                                  |
| -------------- | --------------------------------------------------------- | --------------------------------------------------------------------- |
| window item    | `@GHC_WINDOW_PREFIX_FMT`，live `P:` 展开                  | 首个 running pane 的帧、background、waiting、bell，随后 zoom 与 title |
| session item   | sampled `R` / `G` / `W` / `B` membership，要求 `ACTIVE=1` | clock 派生的 `⠋` / `⠴`、background、waiting、bell                     |
| pane border    | `@GHC_PANE_BORDER_STATE_FMT`                              | 只显示上报状态：`paused` 为 waiting icon，`indeterminate` 为 `⠋`      |
| terminal title | `set-titles-string`                                       | `ACTIVE=1` 时用 sample，否则 live `W/P` aggregation；随后 `#S:#W`     |

- Session spinner 由 1 Hz status clock 以 `%S mod 2` 派生，所有 session 同相位；clock format
  缺失或 malformed 时不显示 marker。Terminal title 的 live 路径取首个 running pane 的帧；pane
  border 不重复绘制应用已写入 `pane_title` 的 spinner。
- 无样式的 frame 与 background icon 在前，沿用 item 颜色；带样式的 icon 在后。Inactive session
  item 引用共享的 `@GHC_SESSION_WAIT_PREFIX_FMT` 与 `@GHC_SESSION_BELL_PREFIX_FMT`，active item 以
  自身颜色绘制 plain symbol。Waiting icon 沿用所在 item 或 border 的背景，scheme 只定义前景：
  `@GHC_SL_FG_WIN{,_ACTIVE,_LAST}_ICON_WAIT`、`@GHC_SL_FG_SESSION_ITEM_WAIT` 与 `@GHC_PSL_FG_WAIT`。
- Pane border 对 `normal` 显示 `@GHC_SYM_PANE_BACKGROUND`，只反映本 pane 的上报，不受同 window
  其他 pane 影响。
- 每个 state 占 2 列（gap + marker），idle 不占位：session item 最多 6 列，window item 最多 4 列
  （bell 只在没有 running 与 waiting 时出现，background 只在没有其他状态时出现）。接受状态变化
  引起的 reflow。

### 4.4 Sampling 与 freshness

- 每个持锁 driver tick 发布一次 `@GHC_SL_SESSION_STATES` = `<sample prefix><tokens>`：`|W$id|`、
  `|R$id|`、`|B$id|` 彼此独立，有两个或三个 state 的 session 另发布 `|2$id|` 或 `|3$id|` 供
  width guard 使用；`|G$id|` 只在 session 没有其他 state 时发布，不计入 count。
  `@GHC_SESSION_STATES_FMT` 按真值表组织，每个 session 的三类 traversal 各求值一次，background
  traversal 只在三者皆无时求值。
- 正常 freshness 约为一个 tick，首个 sample 在 driver 启动或 reload 后约一个 tick 出现。Producer
  停止时 sample 在 12 s 后被自身的 delayed clear 删除；fence 立即清空它，consumer 也因
  `ACTIVE≠1` 立即隐藏。Sample 更新前，session item 与 sampled terminal title 可能保留上一状态。

## 5. Scheduler

### 5.1 Tasks

| Task                | Interval | Budget | Claim              |
| ------------------- | -------: | -----: | ------------------ |
| metrics（仅 macOS） |      4 s |    8 s | 不写 claim         |
| heartbeat           |    300 s |   10 s | claim + 20 s lease |

- Task state 是 server option `generation:sequence:next_due_seconds:lease_until_seconds`。缺失、
  非法、属于其他 generation 或超出时钟偏差上限 `2 × (interval + lease)` 的 state 立即 due
  （metrics 的 15 s lease 常量只用于该上限）；否则 `now ≥ next_due` 且 `now ≥ lease_until` 时
  due。新 generation 的 sequence 从 1 开始。
- Driver 约每 4.1 s tick 一次（4 s delay 加启动开销）。Due 按整秒判断，metrics interval 取 4 s
  才与 tick 对齐。Cache 不含时间值，heartbeat 只修复 hook 遗漏或失败留下的偏差。

### 5.2 State transition

```text
metrics:   observed -> guarded read -> sample -> guarded completion
heartbeat: observed -> guarded claim -> scheduler apply -> guarded completion
```

- Read、claim 与 completion 都比较 `ACTIVE=1`、`GEN` 与 exact task state：metrics 比较
  observed，heartbeat completion 比较 claimed。Completion 写 `lease=0`，task state 是 queue 中
  最后一个 mutation。
- Metrics 不写 claim：每次 option 写入都会重绘所有 client，而 driver lock 已保证 single-flight。
  Guarded read 不写 option，execution deadline 在 read 之前启动；completion 前中断不改变 state，
  下一次 tick 直接重跑。Heartbeat 的 expired lease 由之后的 tick 恢复。
- Timeout 后的 ambiguous mutation 不在进程内重试；失败 outcome 只在 task 仍持有预期 state 时记录。

### 5.3 Driver、lock 与 TERM

每个 client 的 status job 都会启动 `script/status-scheduler.sh`（§2.2），lock 保证 single-flight：

1. 取得 lock，延迟 4 s；读取 `ACTIVE`、`GEN` 与两个 task state，读取失败、inactive 或
   generation 非法时自行发布 session states 后退出。
2. 启动 `ghc-tmux-status scheduler-tick`。Snapshot 完整时经 `GHC_TMUX_STATUS_SCHEDULER_SNAPSHOT`
   传入，Rust 保留原始字符串作为 CAS witness；transport 缺失或 malformed 时 live read。
3. Renderer 以 `0` / `1` 退出时 scheduler 保持 active（`1` 是普通错误边界，由 lease 恢复）；
   其他退出码（panic 101、watchdog 124、missing binary 127、signal >128）时以
   `ACTIVE=1 && GEN=<observed>` 为条件置 `ACTIVE=0`，不会 fence 更新的 generation。

Lock contract：

- 固定 lock path `${TMPDIR:-/tmp}/ghc-tmux-status-scheduler-<uid>-<server pid>.lock` 是唯一的
  driver owner 依据。获取时先写好 owner candidate，再以 `link` 原子发布，lock 不存在空 owner
  窗口；启动 renderer 后 owner 改写为 `<driver pid>:<renderer pid>`。
- Live owner：任一 PID 存活且 lock 在 1 分钟内更新过。超过 1 分钟未更新的 lock 视为 stale，覆盖
  PID 被复用后 owner 看似存活的情况：live owner 启动 renderer 时重写 lock，其后由 30 s watchdog
  约束。
- 获取失败前后都重新检查 live owner；只有 dead 或 stale 的 owner 才能在 server-scoped recovery
  lease（`@GHC_SL_LOCK_RECOVERY_OWNER`，CAS 获取）下被回收。空 lock、未知 owner 状态与 lease
  读取失败均 fail closed。
- Release 只删除仍属于自己的 lock 及本次 invocation 的临时文件；loader 在 fence 之后运行
  `--recover`。接受的代价：owner 在 live check 后立即死亡时，recovery 推迟到下一次 tick。

TERM：任何 `refresh-client` 都会让 tmux SIGTERM 正在运行的 `#()` job 并启动替代 job。Driver 把
TERM 视为重启通知，完成当前周期并等待 renderer 结束，替代 job 因 lock 退出；HUP / INT 则终止
renderer。

### 5.4 Session-state publication

- 每个持锁 tick 恰好尝试一次发布，contender 不采样。发布在执行时采样当前 formats 与 live state：
  先 arm TTL clear（12 s 后只清除仍带本 sample prefix 的值），清空 option，再写入新 sample；
  lifecycle inactive 或 mode 非 status02 时写入空值。发布不受 task generation guard 约束。
- Driver 以版本化 env 把发布交给 renderer。Renderer 校验请求后先在 stdout 写出并 flush 固定 ack
  行，之后才进入任何发布路径；ack 写失败则放弃整个 tick。
- 接管后，发布置于该 tick 首个 mutation queue 的 guard 之前（metrics completion，否则 heartbeat
  claim），与该 queue 共享一次 redraw；该 queue skipped、失败或 timeout 都算已尝试，不重发。没有
  执行 queue 的普通出口（not due、snapshot 读取失败、inactive）单独发布一次；直接调用
  `scheduler-tick` 不发布。
- Driver 在不启动 renderer 的出口以及无法交接时自行发布；renderer 以 `0` / `1` 退出且确认没有
  接管（ack 文件为空或是其他完整行）时补发一次。
- 已确认 ack、ack 无法判定或 renderer 异常退出时都不补发，缺失的 sample 由 TTL 兜底。

### 5.5 Metrics

- CPU：Mach `host_statistics` ticks（FFI）。Memory：`sysctlbyname hw.memsize`（FFI）与
  `vm_stat`。Network：`@GHC_SL_NET_IFACE` 指定的 interface，否则取 `route -n get default` 的
  interface（失败时为 `en0`）；counters 来自 `netstat -bn -I`，速率按毫秒时间戳计算。
- CPU 与 network 只在上一 sample 不超过 10 s 时发布速率（容忍丢失一次 tick），memory 每次成功
  都发布。失败保留上一份 display value，更新 `@GHC_SL_METRIC_LAST_OK` / `_LAST_ERR` /
  `_ERR_COUNT`，下一次 due tick 重试。其他平台不渲染 metric pills，也不运行 metrics task。

## 6. Failure contract 与 process limits

| Failure                                                | Strategy         | Observable result                 |
| ------------------------------------------------------ | ---------------- | --------------------------------- |
| `status off` 或 detached session                       | skip             | attach / resize 后 reconcile      |
| 无可 reconcile 的 session                              | inactive plan    | 只复位 `status-interval`          |
| snapshot 读取或解析失败                                | abort            | 保留旧 status                     |
| guarded commit skipped                                 | yield            | 更新的 writer 胜出                |
| tmux commit failure                                    | retry later      | guards 允许的旧状态保持可见       |
| metric 不支持或失败                                    | degrade          | pill 隐藏或保留 last value        |
| state membership 展开失败                              | degrade          | marker 缺失；下一次 tick 重试     |
| state producer 缺失或挂起                              | expire           | fence 立即隐藏，否则最多保留 12 s |
| renderer exit 1                                        | keep active      | 下一次 tick 或 lease 恢复         |
| renderer 异常退出                                      | fence generation | status02 冻结到下一次 reload      |
| load 时 renderer / driver 不可用，bootstrap 或激活失败 | fallback         | 加载 `status01`                   |

Process limits：Rust process watchdog 30 s（超时 exit 124）；task budget metrics 8 s、heartbeat
10 s，按 phase 检查；tmux command 2 s，metric command 1 s，swap 的 post-commit render child
10 s；stdout / stderr capture 每 stream 4 MiB；timeout 时终止并回收整个 child process group。

## 7. CLI

```text
ghc-tmux-status help                                 # 无参数、--help、-h 同义；首行必须以 ghc-tmux-status 开头
ghc-tmux-status apply [event]                        # standard apply，默认 manual-apply
ghc-tmux-status apply theme-loaded <generation>      # loader bootstrap
ghc-tmux-status scheduler-tick                       # driver 调用
ghc-tmux-status render status02                      # 输出 rich / literal segments 与 lengths，不 commit
ghc-tmux-status dump-state                           # 只读诊断：mode、layout、scheduler、metric health、sessions
ghc-tmux-status session focus <prev|next|index>      # session-navigation.md §4
ghc-tmux-status session swap <prev|next>             # session-navigation.md §5
ghc-tmux-status layout <mode> <status> <width> <session-count> [auto|1|2]
```

`event` 为 `client-resized`、`session-changed`、`session-created`、`session-closed`、
`session-renamed`、`heartbeat` 或 `manual-apply`。`layout` 只做纯计算，省略 rows 时为两行。
`render status02` 与 `dump-state` 只描述 invoking session，其 layout 不活跃时报错。
`GHC_TMUX_STATUS_TRACE=1` 把 trace 写到 stderr，不改变输出。

## 8. 不变量

- `status01` 始终是可用 fallback；无 metrics provider 时 core renderer 照常运行。
- tmux 始终是 native window list 的 owner；pure domain / render module 不调用 tmux；widget
  render 不采样 metrics。
- 只有 loader rotate `GEN` 并激活 scheduler；driver 只能 fence 它观察到的 generation。
- Renderer-owned session state 只由 guarded Rust commit 写入，只由 loader 在 fence 之后清除。
- Loader 与 renderer 从不改写 session-local `status off`。
- Stale generation 与 stale render revision 都无法发布。
- Settled state 的 commit plan 为空，但每次 status02 apply 都写一次 render-revision claim。
- Sampled states、spinner frame 与 metric 值不进入 snapshot、render key 或 cache；它们变化时
  不触发 apply。
- 含 strftime 的 cache 始终低于 tmux 的 time-expansion 上限（§3.4）。
- 外部数据异常只导致 error 或 degrade，不使 renderer panic。

## 9. 验证

`rust/ghc-tmux-status/check.sh` 是统一入口：`cargo fmt --check`、`cargo test`（unit 与
integration）、`cargo clippy --all-targets -- -D warnings`、`bash -n script/*.sh`、
`node --test tests/build.test.mjs` 与 `git diff --check`。它不做 release build，release 只在
`script/build.mjs` 中构建。Integration target 位于 `tests/<domain>/main.rs`，共享 harness 在
`tests/common/`；每个测试拥有独立的 tmux server 与 workspace，真实终端 client attach 在另一个
host server 的 pane 中。

| Target                 | 覆盖                                                                          | 章节                    |
| ---------------------- | ----------------------------------------------------------------------------- | ----------------------- |
| `lifecycle`            | loader、fence、bootstrap、hook gates、folded refresh、`status off`、witness   | §2、§3                  |
| `scheduler`            | claim 与 lease、snapshot transport、driver lock 与 fault、publication handoff | §5                      |
| `render`               | width budget、cache 稳定性、session 名字面量                                  | §3                      |
| `indicator`            | state formats、liveness、sampling、decoration                                 | §4                      |
| `session`              | wrapper、focus、swap、landing、prompt                                         | `session-navigation.md` |
| `tests/build.test.mjs` | runnable check、inputs fingerprint、atomic replace、busy file                 | §2.6                    |
