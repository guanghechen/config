import { existsSync } from "node:fs"
import { homedir } from "node:os"
import path from "node:path"
import type { ExtensionAPI, ExtensionContext, ReadonlyFooterDataProvider, SessionEntry } from "@earendil-works/pi-coding-agent"
import { VERSION } from "@earendil-works/pi-coding-agent"
import { truncateToWidth, visibleWidth } from "@earendil-works/pi-tui"
import { gitOperation, parseGitStatus, renderGitIndicators } from "./git.ts"
import { paintGitIndicator, renderStatusline } from "./render.ts"
import type { IStatuslineState, ITextMeasure } from "./render.ts"

const GIT_TIMEOUT_MS = 3000
const PR_TIMEOUT_MS = 5000
// Catches changes made outside pi, such as a commit from another pane, and advances the
// elapsed time while idle.
const POLL_INTERVAL_MS = 10_000
// Coalesces the burst of edits a single turn usually makes.
const SETTLE_DELAY_MS = 300
const MUTATING_TOOLS: ReadonlySet<string> = new Set(["bash", "edit", "write"])

const measure: ITextMeasure = {
  visibleWidth,
  truncate: (text, width) => truncateToWidth(text, width, "…"),
}

interface IUsageCarrier {
  readonly usage?: { readonly cost?: { readonly total?: number } }
}

/** Same sources as pi's built-in footer: replies, tool results that billed, usage records, summaries. */
function entryCost(entry: SessionEntry): number {
  const carrier: IUsageCarrier | undefined =
    entry.type === "message"
      ? entry.message
      : entry.type === "usage" || entry.type === "compaction" || entry.type === "branch_summary"
        ? entry
        : undefined
  return carrier?.usage?.cost?.total ?? 0
}

/**
 * Replace pi's footer with the Claude Code statusline: path, git, PR, model, context, cost,
 * thinking level, elapsed time and version on one line; extension statuses follow below.
 */
export default function (pi: ExtensionAPI): void {
  let ctx: ExtensionContext | undefined
  let startedAt = Date.now()
  let poll: NodeJS.Timeout | undefined
  let settle: NodeJS.Timeout | undefined
  let requestRender: (() => void) | undefined

  let git: IStatuslineState["git"]
  let gitRunning = false
  let gitRerun = false
  // gh runs again only when the branch changes, since PRs rarely appear mid-session, and never
  // under PI_OFFLINE, which pi itself honors for every startup network request.
  let prBranch: string | undefined
  let prNumber: number | undefined

  /**
   * The working tree for the statusline: null outside a repository, undefined when git failed
   * or timed out, so the caller keeps the last result instead of flickering.
   */
  async function readGit(cwd: string): Promise<IStatuslineState["git"] | null | undefined> {
    const located = await pi.exec("git", ["rev-parse", "--absolute-git-dir"], { cwd, timeout: GIT_TIMEOUT_MS })
    // git exits 128 outside a repository; any other failure is ridden out.
    if (located.code !== 0) return located.code === 128 && !located.killed ? null : undefined
    const dir = located.stdout.trim()
    const status = await pi.exec("git", [
      // A repository's own config may name an fsmonitor hook, which status would run on
      // every poll in whatever directory pi starts.
      "-c", "core.fsmonitor=false",
      // Keeps status from refreshing the index and racing the user's own git commands.
      "--no-optional-locks",
      "status", "--porcelain=v2", "--branch", "--show-stash",
      // Overrides a configured `all`, which walks every untracked directory (119 ms against
      // 16 ms in a 9k-file repository); a new directory then counts as one entry.
      "--untracked-files=normal",
    ], { cwd, timeout: GIT_TIMEOUT_MS })
    if (status.code !== 0) return undefined
    const parsed = parseGitStatus(status.stdout)
    const operation = gitOperation((name) => existsSync(path.join(dir, name)))
    return { branch: parsed.branch, indicators: renderGitIndicators(parsed, operation, paintGitIndicator) }
  }

  async function refreshGit(): Promise<void> {
    if (gitRunning) {
      gitRerun = true
      return
    }
    gitRunning = true
    try {
      do {
        gitRerun = false
        const current = ctx
        if (!current) return
        // The statusline is cosmetic; a spawn error must not reach the unhandled-rejection
        // path of a fire-and-forget refresh.
        const next = await readGit(current.cwd).catch(() => undefined)
        // The session may have been replaced while git ran; its context is stale by then.
        if (ctx !== current) return
        if (next !== undefined) git = next ?? undefined
        if (git?.branch !== prBranch) {
          prBranch = git?.branch
          prNumber = undefined
          if (git && !process.env.PI_OFFLINE) void lookupPr(current.cwd, git.branch)
        }
        requestRender?.()
      } while (gitRerun)
    } finally {
      gitRunning = false
    }
  }

  async function lookupPr(cwd: string, branch: string): Promise<void> {
    const args = ["pr", "view", "--json", "number", "--jq", ".number"]
    const result = await pi.exec("gh", args, { cwd, timeout: PR_TIMEOUT_MS }).catch(() => undefined)
    const number = result?.code === 0 ? Number(result.stdout.trim()) : Number.NaN
    // The branch may have changed while gh ran.
    if (prBranch !== branch || !Number.isInteger(number) || number <= 0) return
    prNumber = number
    requestRender?.()
  }

  /**
   * Everything is recomputed per frame rather than cached: for 800 to 4000 session entries
   * the context estimate costs 0.1 to 0.5 ms and the cost sum under 0.03 ms.
   */
  function statuslineState(current: ExtensionContext, footerData: ReadonlyFooterDataProvider): IStatuslineState {
    const model = current.model
    const context = current.getContextUsage()
    return {
      cwd: current.sessionManager.getCwd(),
      home: homedir(),
      sessionName: current.sessionManager.getSessionName(),
      git,
      pr: git ? prNumber : undefined,
      model: model && {
        // Display names may carry a parenthesized note, as in the Claude statusline.
        name: (model.name || model.id).replace(/\s*\([^)]*\)\s*$/, ""),
        provider: footerData.getAvailableProviderCount() > 1 ? model.provider : undefined,
      },
      context: context
        ? { tokens: context.tokens, window: context.contextWindow }
        : model && { tokens: null, window: model.contextWindow },
      costUsd: current.sessionManager.getEntries().reduce((sum, entry) => sum + entryCost(entry), 0),
      thinking: model?.reasoning ? pi.getThinkingLevel() : undefined,
      elapsedMs: Date.now() - startedAt,
      version: VERSION,
    }
  }

  function scheduleRefresh(): void {
    clearTimeout(settle)
    settle = setTimeout(() => void refreshGit(), SETTLE_DELAY_MS)
  }

  pi.on("session_start", (_event, startCtx) => {
    if (startCtx.mode !== "tui") return
    ctx = startCtx
    startedAt = Date.now()
    startCtx.ui.setFooter((tui, _theme, footerData) => {
      requestRender = () => tui.requestRender()
      const unsubscribe = footerData.onBranchChange(() => void refreshGit())
      return {
        dispose(): void {
          unsubscribe()
          requestRender = undefined
        },
        invalidate(): void {},
        render(width: number): string[] {
          const current = ctx
          if (!current) return []
          const lines = [renderStatusline(statuslineState(current, footerData), width, measure)]
          const statuses = [...footerData.getExtensionStatuses()]
            .sort(([a], [b]) => a.localeCompare(b))
            .map(([, text]) => text.replace(/\s+/g, " ").trim())
          if (statuses.length > 0) lines.push(truncateToWidth(statuses.join(" "), width, "…"))
          return lines
        },
      }
    })
    poll = setInterval(() => {
      void refreshGit()
    }, POLL_INTERVAL_MS)
    poll.unref()
    void refreshGit()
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
