/**
 * Git working-tree state for the statusline, ported from the user's Claude Code statusline.
 */

export interface IGitChangeCounts {
  readonly modified: number
  readonly added: number
  readonly deleted: number
  readonly renamed: number
}

export interface IGitStatus {
  /** Branch name, or `@<short oid>` when HEAD is detached; empty outside a branch header. */
  readonly branch: string
  readonly ahead: number
  readonly behind: number
  readonly stash: number
  readonly conflicts: number
  readonly untracked: number
  readonly staged: IGitChangeCounts
  readonly unstaged: IGitChangeCounts
}

/** What an indicator reports; the statusline maps each role to a color. */
export type IGitIndicatorRole =
  | "operation"
  | "conflict"
  | "ahead"
  | "behind"
  | "stash"
  | "staged"
  | "unstaged"
  | "untracked"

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
  let oid = ""
  let head = ""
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
      if (line.startsWith("# branch.oid ")) oid = line.slice("# branch.oid ".length)
      else if (line.startsWith("# branch.head ")) head = line.slice("# branch.head ".length)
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

  const branch = head === "(detached)" ? `@${oid.slice(0, 7)}` : head
  return { branch, ahead, behind, stash, conflicts, untracked, staged, unstaged }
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
 * Indicators glued together as in the Claude statusline, such as `⚡rebase↑2●1+3?4`, or an
 * empty string for a clean, synced tree.
 */
export function renderGitIndicators(
  status: IGitStatus,
  operation: string | undefined,
  paint: (role: IGitIndicatorRole, text: string) => string,
): string {
  const parts: string[] = []
  const push = (role: IGitIndicatorRole, symbol: string, count: number): void => {
    if (count > 0) parts.push(paint(role, `${symbol}${count}`))
  }

  if (operation) parts.push(paint("operation", `⚡${operation}`))
  push("conflict", "✖", status.conflicts)
  push("ahead", "↑", status.ahead)
  push("behind", "↓", status.behind)
  push("stash", "⚑", status.stash)
  for (const [role, counts] of [["staged", status.staged], ["unstaged", status.unstaged]] as const) {
    push(role, "●", counts.modified)
    push(role, "+", counts.added)
    push(role, "−", counts.deleted)
    push(role, "→", counts.renamed)
  }
  push("untracked", "?", status.untracked)

  return parts.join("")
}
