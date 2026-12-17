# Statusline 性能决策

> 保护的系统 contract：`statusline.md`

## 1. 范围

本文记录 statusline 的成本模型、当前性能决策与支撑它们的测量，是测量数据的唯一位置；
correctness contract 一律以 `statusline.md` 为准。本文不预先批准任何新优化。

## 2. 成本模型

- Latency floor 来自 process startup 与 tmux IPC，而非 pure Rust composition（2026-07-22 release，
  4 sessions、1 client，median）：`help` 6.6 ms、一次 tmux read 8.5 ms、read-only render 16.8 ms、
  driver 加 nothing-due tick 72.7 ms、due metrics tick 63.0 ms。
- 每次 option 写入（含同值）都让所有 attached client 全量重绘，同一 queue 只重绘一次，因此写入
  成本按 queue 计；每次 status02 apply 都写一次 render-revision claim（`statusline.md` §3.5）。
  任何 `refresh-client` 都会 SIGTERM 并重启正在运行的 `#()` job，包括 driver。
- tmux 以 8 KiB buffer 做 time expansion，超出时整段为空；commit plan 按 8 KiB 分块以容纳两层
  `if-shell` quoting，cache 跨过分块边界就多一次 tmux 调用。
- tmux format 在每次 redraw 时为每个 client 求值，`S:` / `W:` / `P:` traversal 随 session、window
  与 pane 数增长。

## 3. 当前决策

各决策保护的 contract 位于 `statusline.md`：3.1 → §4.3、§4.4；3.2 → §3.3；3.3 → §5.2、§5.4；
3.4 → §3.4、§3.5；3.5 → §3.1、§5.3；3.6 → §5.5。

### 3.1 Sampled session membership

Lock owner 每 tick 发布一次 sample；session item 与 sampled terminal title 只做 typed membership
match（每个 item 三次：`R`、`W`、`B`），spinner 从 1 Hz clock 派生；window item 保留 live `P:`
展开。逐 item `S/W/P` traversal 的成本随 item、client 与 redraw 次数相乘：20 items 下 median
+5.121 ms，而单次 sample traversal（20 sessions）为 +0.903 ms（2026-08-12，tmux 3.7b）。Sample
中 running 与 waiting 各需一次 `W/P`（waiting 在 22 sessions / 25 panes 下增加 +0.311 ms，
2026-11-12）；bell 是对 `@GHC_WINDOW_BELL_FMT` 的独立 `W:` pass，每个有 bell 的 window 至多再执行
两次 `P:`。Scheduler inactive 时 terminal title 使用 running / waiting / bell 的 live `W/P`
aggregation，不在 active hot path 上。

### 3.2 Bounded width guard

Guard 匹配 sampler 发布的 count token（`|2$id|` / `|3$id|`），先比较静态上下界，只在
`[threshold, threshold + 4 × visible)` 区间内展开：guard 在每个 metric 中重复，又受 time-expansion
上限约束（§2），expression 不能随 state 组合变长。40 total / 10 visible、wide width 下，相对静态
阈值的 median 增量为 direct +1.070 ms、bounded +0.076 ms（2026-09-21，tmux next-3.9；count token
的 match 次数与 expression 长度和被测版本相同）。

### 3.3 Scheduler tick 的写入批次

Session-state publication 由 tick 中首个 mutation queue 携带。Metrics 不写 claim，以不写 option
的 guarded read 加一次携带 publication 的 completion 完成，execution deadline 在 read 之前启动；
heartbeat 为 claim、render revision、completion 三批；没有 metrics 的 tick 只发布一次（heartbeat
到期时由 claim 携带）。每一批写入都让所有 client 全量重绘，而 driver lock 已保证 single-flight。
Full redraws / metrics tick（含 heartbeat 摊销）2.20 → 1.33，终端输出 8.15 → 4.43 KiB/s
（2026-11-05，1 client、40 s 窗口，directional）。

### 3.4 精简 commit

Layout、status、render key、witness 与 row formats 全部 settled 时只提交 stale length，resize 因此
不重写 cache：91/92 列 30-run A/B，plan commands 10 → 1，total median 25.000 → 23.230 ms
（2026-07-24）。Standard / bootstrap 的最终 chunk 折叠 client-guarded `refresh-client -S`，省去
一次 tmux 调用；scheduler commit 从不 refresh，以免重启 driver 所在的 `#()` job。One-client
non-empty 30-run A/B：commit median 25.010 → 12.280 ms（2026-07-24）。

### 3.5 Hot-path 读取

Apply snapshot 只读 render 所需的 15 个 options，完整诊断集只在 `dump-state` 读取；driver 把已读
的 lifecycle / task snapshot 经 env 交给 Rust，Rust 保留原始字符串作为 CAS witness。Nothing-due
tick median 59.164 → 54.142 ms（50-run A/B，2026-07-24）；live no-op apply 16.660 → 14.993 ms
（2026-07-22）。

### 3.6 macOS native metrics

CPU ticks（Mach `host_statistics`）与内存总量（`sysctlbyname`）经 FFI 读取，省去 subprocess；
`vm_stat`、`route` 与 `netstat` 仍是 subprocess（各受 1 s timeout 约束），它们尚不是主要瓶颈，
native 替代的语义也未证明（§4）。单次 `route` / `vm_stat` / `netstat` 约 5.5 ms（2026-07-22）。

## 4. 拒绝与延后

| Direction                                      | Decision | Revisit condition                                                                |
| ---------------------------------------------- | -------- | -------------------------------------------------------------------------------- |
| Persistent daemon                              | Reject   | process cost 明显超过 lifecycle complexity                                       |
| Simple hook single-flight gate                 | Reject   | 先有 dirty-generation replay contract                                            |
| 无 exact CAS 的 state transport                | Reject   | 不削弱 tmux single-writer boundary                                               |
| Precompute grouping / order                    | Defer    | phase trace 显示 pure render 稳定超过 5–10 ms（4/10/20 prototype 未改善 median） |
| `vm_stat` / `route` / `netstat` 的 native 替代 | Defer    | command cost 成为主要瓶颈且 FFI 语义可证明                                       |
| 调整 commit 分块策略                           | Defer    | cache 重发（只在 render key 变化时发生）成为热点                                 |
| 进一步削减 tmux format expansion               | Defer    | 目标规模下 tmux server CPU 不可忽略                                              |

## 5. 新优化的门槛

- 先给出 reproducible workload 与 baseline；latency claim 只来自 release build 与 isolated tmux
  server，优先在同一 server 上交替执行 old / new A/B，并记录 workload、client / session 数、run
  数、median、p95 与 mean。
- Standalone shell 或 hyperfine 数据只算 directional evidence；不按估算的 process count 批准实现；
  一次只验证一个 behavior-preserving 优化；结论只适用于被测 workload，noisy p95 不外推为 tail
  latency。
- 不得为速度移除 generation / revision guard、重试 timeout-ambiguous 的 claim / completion、在没有
  exact witness 时拆分 state ownership，或去掉 `status01` fallback、process timeout、process-group
  reap 与 capture limit。
