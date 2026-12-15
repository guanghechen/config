import type { IGitIndicatorRole } from "./git.ts"

/**
 * The user's Claude Code statusline, rendered for pi: one line of segments separated by `│`,
 * with the same Nerd Font icons and ANSI colors, so both agents look alike under every
 * terminal palette ghc-theme applies.
 */

export interface IStatuslineState {
  readonly cwd: string
  readonly home: string | undefined
  readonly sessionName: string | undefined
  readonly git: { readonly branch: string; readonly indicators: string } | undefined
  readonly pr: number | undefined
  /** `provider` is set only when several providers could serve the model. */
  readonly model: { readonly name: string; readonly provider: string | undefined } | undefined
  readonly context: { readonly tokens: number | null; readonly window: number } | undefined
  readonly costUsd: number
  /** Thinking level, for models that reason. */
  readonly thinking: string | undefined
  readonly elapsedMs: number
  readonly version: string
}

export interface ITextMeasure {
  visibleWidth(text: string): number
  truncate(text: string, width: number): string
}

interface ISegment {
  readonly text: string
  /** Segments with lower priority are dropped first when the line is too wide. */
  readonly priority: number
}

const ANSI = {
  reset: "\x1b[0m",
  gray: "\x1b[90m",
  red: "\x1b[91m",
  redBold: "\x1b[91;1m",
  green: "\x1b[92m",
  yellow: "\x1b[93m",
  blue: "\x1b[94m",
  magenta: "\x1b[95m",
  cyan: "\x1b[96m",
} as const

const GIT_ROLE_COLORS: Readonly<Record<IGitIndicatorRole, string>> = {
  operation: ANSI.redBold,
  conflict: ANSI.redBold,
  ahead: ANSI.blue,
  behind: ANSI.magenta,
  stash: ANSI.blue,
  staged: ANSI.green,
  unstaged: ANSI.yellow,
  untracked: ANSI.gray,
}

// Nerd Font glyphs of the Claude statusline; escaped so editors cannot drop them silently.
const ICON = {
  path: "\u{f10ea}",
  branch: "\u{ea68}",
  pr: "\u{f407}",
  model: "\u{f0626}",
  context: "\u{f035b}",
  effort: "\u{f14de}",
  elapsed: "\u{f13ab}",
  version: "\u{f412}",
} as const

const SEPARATOR = ` ${ANSI.gray}│${ANSI.reset} `

// C0 and C1 controls and DEL. Directory, session and model names reach the terminal
// verbatim, so an embedded ESC or BEL could drive it: OSC 52 writes the clipboard and OSC 0
// the window title.
const CONTROL_CHARACTERS = /[\u0000-\u001f\u007f-\u009f]/g

export function paintGitIndicator(role: IGitIndicatorRole, text: string): string {
  return `${GIT_ROLE_COLORS[role]}${text}${ANSI.reset}`
}

/** The statusline fitted to `width`: low-priority segments go first, then the tail is cut. */
export function renderStatusline(state: IStatuslineState, width: number, measure: ITextMeasure): string {
  let kept = statuslineSegments(state)
  const line = (): string => kept.map((segment) => segment.text).join(SEPARATOR)
  while (kept.length > 1 && measure.visibleWidth(line()) > width) {
    const lowest = kept.reduce((min, segment) => (segment.priority < min.priority ? segment : min))
    kept = kept.filter((segment) => segment !== lowest)
  }
  return measure.truncate(line(), width)
}

function statuslineSegments(state: IStatuslineState): ISegment[] {
  const { reset, gray, red, green, yellow, blue, magenta, cyan } = ANSI
  const segments: ISegment[] = []
  const add = (priority: number, text: string): void => {
    segments.push({ text, priority })
  }

  const name = state.sessionName ? `${gray} • ${plain(state.sessionName)}` : ""
  add(9, `${blue}${ICON.path} ${plain(abbreviatePath(state.cwd, state.home))}${name}${reset}`)
  if (state.git) {
    const indicators = state.git.indicators ? ` ${state.git.indicators}` : ""
    add(8, `${magenta}${ICON.branch} ${plain(state.git.branch)}${indicators}${reset}`)
  }
  if (state.pr !== undefined) add(4, `${magenta}${ICON.pr} #${state.pr}${reset}`)
  if (state.model) {
    const provider = state.model.provider ? `${gray} @${plain(state.model.provider)}` : ""
    add(7, `${cyan}${ICON.model} ${plain(state.model.name)}${provider}${reset}`)
  }
  if (state.context && state.context.window > 0) {
    const { tokens, window } = state.context
    const percent = tokens === null ? 0 : (tokens / window) * 100
    const color = percent >= 80 ? red : percent >= 50 ? yellow : green
    const used = tokens === null ? "?" : formatTokens(tokens, 1)
    add(6, `${color}${ICON.context} ${used}/${formatTokens(window, 0)}${reset}`)
  }
  add(3, `${yellow}$${state.costUsd.toFixed(2)}${reset}`)
  if (state.thinking) {
    const level = state.thinking
    const color = level === "max" || level === "xhigh" ? red : level === "high" ? yellow : gray
    add(5, `${color}${ICON.effort} ${level}${reset}`)
  }
  if (state.elapsedMs >= 1000) add(1, `${gray}${ICON.elapsed} ${formatDuration(state.elapsedMs)}${reset}`)
  add(0, `${gray}${ICON.version} ${state.version}${reset}`)
  return segments
}

function plain(text: string): string {
  return text.replace(CONTROL_CHARACTERS, "")
}

/**
 * Abbreviate every directory but the last to its first letter, keeping the dot of hidden
 * ones, after replacing the home directory with `~`.
 *
 * ```ts
 * abbreviatePath("/home/u/.config/pi", "/home/u") // "~/.c/pi"
 * ```
 */
export function abbreviatePath(cwd: string, home: string | undefined): string {
  const display = home && (cwd === home || cwd.startsWith(`${home}/`)) ? `~${cwd.slice(home.length)}` : cwd
  const parts = display.split("/")
  if (parts.length <= 1) return display
  const parents = parts.slice(0, -1).map((part) => {
    if (part === "~" || part === "") return part
    return part[0] === "." ? part.slice(0, 2) : part[0]
  })
  return [...parents, parts.at(-1)].join("/")
}

/** Largest two units of an elapsed time, such as `1h 5m` or `42s`; days keep three. */
export function formatDuration(ms: number): string {
  const seconds = Math.floor(ms / 1000)
  const d = Math.floor(seconds / 86400)
  const h = Math.floor((seconds % 86400) / 3600)
  const m = Math.floor((seconds % 3600) / 60)
  const s = seconds % 60
  if (d > 0) return `${d}d ${h}h ${m}m`
  if (h > 0) return `${h}h ${m}m`
  if (m > 0) return `${m}m ${s}s`
  return `${s}s`
}

/** Token counts in thousands, switching to millions for context windows of a million or more. */
export function formatTokens(count: number, digits: number): string {
  if (count >= 1_000_000) return `${Number((count / 1_000_000).toFixed(1))}M`
  return `${(count / 1000).toFixed(digits)}k`
}
