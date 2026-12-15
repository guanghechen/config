/**
 * Git working-tree indicators for the footer, ported from the user's Claude Code statusline.
 * The branch itself is left to pi's built-in footer.
 */

export interface IGitChangeCounts {
  readonly modified: number
  readonly added: number
  readonly deleted: number
  readonly renamed: number
}

export interface IGitStatus {
  readonly ahead: number
  readonly behind: number
  readonly stash: number
  readonly conflicts: number
  readonly untracked: number
  readonly staged: IGitChangeCounts
  readonly unstaged: IGitChangeCounts
}

/** Theme roles the indicators are painted with. */
export type IGitIndicatorRole = "error" | "accent" | "success" | "warning" | "dim"

// Marker files git keeps in its directory while an operation waits for the user.
const OPERATION_MARKERS: ReadonlyArray<readonly [string, string]> = [
  ["MERGE_HEAD", "merge"],
  ["rebase-merge", "rebase"],
  ["rebase-apply", "rebase"],
  ["CHERRY_PICK_HEAD", "pick"],
  ["REVERT_HEAD", "revert"],
  ["BISECT_LOG", "bisect"],
]

/**
 * Parse `git status --porcelain=v2 --branch --show-stash`. Entries are `1 XY ...` ordinary,
 * `2 XY ...` renamed or copied, `u XY ...` unmerged and `? path` untracked; X is the index
 * and Y the worktree side.
 */
export function parseGitStatus(output: string): IGitStatus {
  let ahead = 0
  let behind = 0
  let stash = 0
  let conflicts = 0
  let untracked = 0
  const staged = { modified: 0, added: 0, deleted: 0, renamed: 0 }
  const unstaged = { modified: 0, added: 0, deleted: 0, renamed: 0 }

  for (const line of output.split("\n")) {
    const kind = line[0]
    if (kind === "#") {
      const ab = /^# branch\.ab \+(\d+) -(\d+)$/.exec(line)
      if (ab) {
        ahead = Number(ab[1])
        behind = Number(ab[2])
      }
      const stashed = /^# stash (\d+)$/.exec(line)
      if (stashed) stash = Number(stashed[1])
    } else if (kind === "u") {
      conflicts++
    } else if (kind === "?") {
      untracked++
    } else if (kind === "1" || kind === "2") {
      countChange(staged, line[2])
      countChange(unstaged, line[3])
    }
  }
  return { ahead, behind, stash, conflicts, untracked, staged, unstaged }
}

function countChange(counts: { -readonly [K in keyof IGitChangeCounts]: number }, code: string | undefined): void {
  if (code === "M") counts.modified++
  else if (code === "A") counts.added++
  else if (code === "D") counts.deleted++
  else if (code === "R") counts.renamed++
}

/** The operation in progress, judged by which marker files exist in the git directory. */
export function gitOperation(exists: (name: string) => boolean): string | undefined {
  return OPERATION_MARKERS.find(([marker]) => exists(marker))?.[1]
}

/**
 * Compact indicators such as `⚡rebase ↑2 ●1 +3 ?4`, or undefined for a clean, synced tree so
 * the footer does not reserve an empty line.
 */
export function renderGitIndicators(
  status: IGitStatus,
  operation: string | undefined,
  paint: (role: IGitIndicatorRole, text: string) => string,
): string | undefined {
  const parts: string[] = []
  const push = (role: IGitIndicatorRole, symbol: string, count: number): void => {
    if (count > 0) parts.push(paint(role, `${symbol}${count}`))
  }

  if (operation) parts.push(paint("error", `⚡${operation}`))
  push("error", "✖", status.conflicts)
  push("accent", "↑", status.ahead)
  push("accent", "↓", status.behind)
  push("accent", "⚑", status.stash)
  for (const [role, counts] of [["success", status.staged], ["warning", status.unstaged]] as const) {
    push(role, "●", counts.modified)
    push(role, "+", counts.added)
    push(role, "−", counts.deleted)
    push(role, "→", counts.renamed)
  }
  push("dim", "?", status.untracked)

  return parts.length > 0 ? parts.join(" ") : undefined
}
