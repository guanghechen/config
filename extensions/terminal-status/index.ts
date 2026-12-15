import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent"

/**
 * Report "waiting for you" and "done" to the terminal, matching the user's Claude Code hooks
 * so tmux shows pi panes like Claude panes.
 *
 * Busy and idle come from pi itself (`terminal.showTerminalProgress`: OSC 9;4 states 3 and
 * 0). Pi has no paused state, so a blocking extension prompt during a run reports 4, which
 * tmux records as `pane_pb_state=paused`. A BEL marks both a wait and a settled run; tmux's
 * monitor-bell and the outer terminal decide whether to surface it.
 */

const PROGRESS_BUSY = "\x1b]9;4;3\x07"
const PROGRESS_PAUSED = "\x1b]9;4;4\x07"
const PROGRESS_CLEAR = "\x1b]9;4;0\x07"
const BEL = "\x07"

export default function (pi: ExtensionAPI): void {
  let paused = false

  // tmux keeps a pane's last report, and pi clears progress only when a run ends or pi
  // stops; a killed predecessor in the pane would otherwise leave pi looking busy.
  pi.on("session_start", (_event, ctx) => {
    if (ctx.isIdle()) emit(ctx, PROGRESS_CLEAR)
  })

  // A prompt opened while idle came from the user's own command; they are already here.
  pi.on("ui_prompt_start", (_event, ctx) => {
    if (ctx.isIdle()) return
    paused = true
    emit(ctx, PROGRESS_PAUSED + BEL)
  })

  pi.on("ui_prompt_end", (_event, ctx) => {
    if (!paused) return
    paused = false
    emit(ctx, ctx.isIdle() ? PROGRESS_CLEAR : PROGRESS_BUSY)
  })

  // An aborted run was stopped by the user at the keyboard, so there is nobody to call.
  pi.on("agent_settled", (event, ctx) => {
    if (!event.aborted) emit(ctx, BEL)
  })
}

// RPC mode also has a UI, but its stdout is the protocol stream.
function emit(ctx: ExtensionContext, sequence: string): void {
  if (ctx.mode !== "tui" || !process.stdout.isTTY) return
  process.stdout.write(sequence)
}
