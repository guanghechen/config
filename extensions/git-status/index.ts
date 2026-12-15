import { existsSync } from "node:fs"
import path from "node:path"
import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent"
import { gitOperation, parseGitStatus, renderGitIndicators } from "./status.ts"

const STATUS_KEY = "git"
const GIT_TIMEOUT_MS = 3000
// Catches changes made outside pi, such as a commit from another pane.
const POLL_INTERVAL_MS = 10_000
// Coalesces the burst of edits a single turn usually makes.
const SETTLE_DELAY_MS = 300
const MUTATING_TOOLS: ReadonlySet<string> = new Set(["bash", "edit", "write"])

/** Show staged, unstaged, untracked, stash, ahead/behind and in-progress operations in the footer. */
export default function (pi: ExtensionAPI): void {
  let ctx: ExtensionContext | undefined
  let poll: NodeJS.Timeout | undefined
  let settle: NodeJS.Timeout | undefined
  let running = false
  let rerun = false
  let gitDir: string | undefined

  async function git(cwd: string, args: readonly string[]): Promise<string | undefined> {
    // --no-optional-locks keeps status from refreshing the index and racing the user's git.
    const result = await pi.exec("git", ["--no-optional-locks", ...args], { cwd, timeout: GIT_TIMEOUT_MS })
    return result.code === 0 ? result.stdout : undefined
  }

  async function render(current: ExtensionContext): Promise<string | undefined> {
    // Only a found repository is cached, so a later `git init` or clone shows up on the next poll.
    gitDir ??= (await git(current.cwd, ["rev-parse", "--absolute-git-dir"]))?.trim()
    const dir = gitDir
    if (dir === undefined) return undefined
    const output = await git(current.cwd, ["status", "--porcelain=v2", "--branch", "--show-stash"])
    if (output === undefined) return undefined
    const operation = gitOperation((name) => existsSync(path.join(dir, name)))
    const { theme } = current.ui
    return renderGitIndicators(parseGitStatus(output), operation, (role, text) => theme.fg(role, text))
  }

  async function refresh(): Promise<void> {
    if (running) {
      rerun = true
      return
    }
    running = true
    try {
      do {
        rerun = false
        const current = ctx
        if (!current) return
        // The indicators are cosmetic; a failed git call or theme lookup must not reach the
        // unhandled-rejection path of a fire-and-forget refresh.
        const text = await render(current).catch(() => undefined)
        // The session may have been replaced while git ran; its context is stale by then.
        if (ctx === current) current.ui.setStatus(STATUS_KEY, text)
      } while (rerun)
    } finally {
      running = false
    }
  }

  function scheduleRefresh(): void {
    clearTimeout(settle)
    settle = setTimeout(() => void refresh(), SETTLE_DELAY_MS)
  }

  pi.on("session_start", (_event, startCtx) => {
    if (!startCtx.hasUI) return
    ctx = startCtx
    poll = setInterval(() => void refresh(), POLL_INTERVAL_MS)
    poll.unref()
    void refresh()
  })

  pi.on("session_shutdown", () => {
    ctx = undefined
    clearInterval(poll)
    clearTimeout(settle)
  })

  pi.on("tool_execution_end", (event) => {
    if (MUTATING_TOOLS.has(event.toolName)) scheduleRefresh()
  })

  pi.on("agent_settled", () => scheduleRefresh())
}
