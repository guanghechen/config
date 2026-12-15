import assert from "node:assert/strict"
import test from "node:test"
import type { IStatuslineState, ITextMeasure } from "./render.ts"
import { abbreviatePath, formatDuration, formatTokens, paintGitIndicator, renderStatusline } from "./render.ts"

const strip = (text: string): string => text.replace(/\x1b\[[0-9;]*m/g, "")
// Glyphs of the Claude statusline, escaped like the ICON table in render.ts.
const I = {
  path: "\u{f10ea}",
  branch: "\u{ea68}",
  pr: "\u{f407}",
  model: "\u{f0626}",
  context: "\u{f035b}",
  effort: "\u{f14de}",
  elapsed: "\u{f13ab}",
  version: "\u{f412}",
}
// Nerd Font icons and box-drawing characters are one cell wide, like ASCII.
const measure: ITextMeasure = {
  visibleWidth: (text) => [...strip(text)].length,
  truncate: (text, width) => ([...strip(text)].length <= width ? text : [...strip(text)].slice(0, width - 1).join("") + "…"),
}

const state: IStatuslineState = {
  cwd: "/home/u/.config/pi",
  home: "/home/u",
  sessionName: undefined,
  git: { branch: "pi", indicators: paintGitIndicator("unstaged", "●2") + paintGitIndicator("untracked", "?1") },
  pr: 42,
  model: { name: "GPT-6.3 Astra", provider: undefined },
  context: { tokens: 12_345, window: 1_050_000 },
  costUsd: 1.234,
  thinking: "high",
  elapsedMs: 65_000,
  version: "1.10.0",
}

test("paths keep the last directory and abbreviate the rest", () => {
  assert.equal(abbreviatePath("/home/u/.config/pi", "/home/u"), "~/.c/pi")
  assert.equal(abbreviatePath("/home/u", "/home/u"), "~")
  assert.equal(abbreviatePath("/home/user2/x", "/home/u"), "/h/u/x")
  assert.equal(abbreviatePath("/srv/app", undefined), "/s/app")
})

test("durations and token counts use compact units", () => {
  assert.equal(formatDuration(42_000), "42s")
  assert.equal(formatDuration(65_000), "1m 5s")
  assert.equal(formatDuration(3_900_000), "1h 5m")
  assert.equal(formatDuration(90_000_000), "1d 1h 0m")
  assert.equal(formatTokens(12_345, 1), "12.3k")
  assert.equal(formatTokens(200_000, 0), "200k")
  assert.equal(formatTokens(1_050_000, 0), "1.1M")
  assert.equal(formatTokens(1_000_000, 0), "1M")
})

test("a wide terminal shows every segment in the Claude statusline order", () => {
  assert.equal(
    strip(renderStatusline(state, 200, measure)),
    `${I.path} ~/.c/pi │ ${I.branch} pi ●2?1 │ ${I.pr} #42 │ ${I.model} GPT-6.3 Astra │ ${I.context} 12.3k/1.1M │ $1.23 │ ` +
      `${I.effort} high │ ${I.elapsed} 1m 5s │ ${I.version} 1.10.0`,
  )
})

test("optional segments appear only when there is something to show", () => {
  const line = strip(renderStatusline({
    ...state,
    sessionName: "refactor",
    git: { branch: "main", indicators: "" },
    pr: undefined,
    model: { name: "Claude Opus 5.5", provider: "anthropic" },
    context: { tokens: null, window: 200_000 },
    thinking: undefined,
    elapsedMs: 0,
  }, 200, measure))
  assert.equal(
    line,
    `${I.path} ~/.c/pi • refactor │ ${I.branch} main │ ${I.model} Claude Opus 5.5 @anthropic │ ${I.context} ?/200k │ ` +
      `$1.23 │ ${I.version} 1.10.0`,
  )
})

test("context and thinking colors follow the Claude thresholds", () => {
  const colorOf = (line: string, marker: string): string | undefined =>
    new RegExp(`(\\x1b\\[[0-9;]*m)${marker}`).exec(line)?.[1]
  const at = (tokens: number): string | undefined =>
    colorOf(renderStatusline({ ...state, context: { tokens, window: 100 } }, 200, measure), I.context)
  assert.equal(at(49), "\x1b[92m")
  assert.equal(at(50), "\x1b[93m")
  assert.equal(at(80), "\x1b[91m")
  const effort = (thinking: string): string | undefined =>
    colorOf(renderStatusline({ ...state, thinking }, 200, measure), I.effort)
  assert.equal(effort("xhigh"), "\x1b[91m")
  assert.equal(effort("high"), "\x1b[93m")
  assert.equal(effort("low"), "\x1b[90m")
})

test("a narrow terminal drops low-priority segments before cutting the line", () => {
  assert.equal(
    strip(renderStatusline(state, 60, measure)),
    `${I.path} ~/.c/pi │ ${I.branch} pi ●2?1 │ ${I.model} GPT-6.3 Astra │ ${I.context} 12.3k/1.1M`,
  )
  const tiny = strip(renderStatusline(state, 8, measure))
  assert.equal(tiny, `${I.path} ~/.c/…`)
})

test("control characters in names cannot reach the terminal", () => {
  // Injected sequences avoid SGR (`…m`), which the check below strips as the statusline's own.
  const line = renderStatusline({
    ...state,
    cwd: "/tmp/repo-\x1b]0;PWNED\x07-\x1b]52;c;ZWNobyBoaQ==\x07",
    sessionName: "s\u009d0;x\x07",
    model: { name: "M\x1b[2J", provider: "p\x7f" },
  }, 400, measure)
  const text = line.replace(/\x1b\[[0-9;]*m/g, "")
  assert.doesNotMatch(text, /[\u0000-\u001f\u007f-\u009f]/)
  assert.match(text, /repo-\]0;PWNED-\]52;c;ZWNobyBoaQ== • s0;x/)
  assert.match(text, /M\[2J @p/)
})
