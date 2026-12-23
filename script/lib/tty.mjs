import { execFileSync } from "node:child_process"

// Returns the tty that reports about this Claude session go to, or null. A session without a
// terminal of its own -- headless, or nested in another session's tool call -- reports nothing,
// so it cannot overwrite the state of the pane it runs under. Inside tmux the pane's pty wins:
// tmux watches it for bells and progress even when Claude runs in a program nested in the
// pane, such as an editor's terminal.
export function sessionTty() {
  const own = terminalTty()
  return own && (tmuxPaneTty() ?? own)
}

// Claude Code spawns hooks detached, so they have no controlling terminal and no /dev/tty.
// It runs them through a shell, so its own tty is at most two parents up. Stop there:
// walking further would reach an outer session's terminal when this Claude is itself
// nested in a tool call.
function terminalTty() {
  let pid = process.ppid
  for (let depth = 0; depth < 2 && pid > 1; depth++) {
    const [ppid, tty] = psRow(pid)
    if (tty && !/^\?+$/.test(tty)) return `/dev/${tty}`
    pid = Number(ppid)
  }
  return null
}

// timeout guards against the hook subprocess blocking forever if the tmux server hangs
function tmuxPaneTty() {
  const pane = process.env.TMUX_PANE
  if (!pane || !process.env.TMUX) return null
  try {
    const out = execFileSync("tmux", ["display", "-p", "-t", pane, "#{pane_tty}"], {
      encoding: "utf-8",
      timeout: 1000,
    })
    return out.trim() || null
  } catch {
    return null
  }
}

// timeout guards against the hook subprocess blocking forever on a stuck ps
function psRow(pid) {
  try {
    const out = execFileSync("ps", ["-o", "ppid=,tty=", "-p", String(pid)], {
      encoding: "utf-8",
      timeout: 1000,
    })
    return out.trim().split(/\s+/)
  } catch {
    return []
  }
}
