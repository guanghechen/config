import assert from "node:assert/strict"
import { spawnSync } from "node:child_process"
import { chmodSync, existsSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import path from "node:path"
import { after, test } from "node:test"
import { fileURLToPath } from "node:url"
import { advanceProgress, isWaiting } from "./progress-state.mjs"

const script = fileURLToPath(new URL("progress.mjs", import.meta.url))
const settingsPath = fileURLToPath(new URL("../../settings.json", import.meta.url))
const states = { "\x1b]9;4;4\x07": "waiting", "\x1b]9;4;0\x07": "idle" }
const temporaryRoot = realpathSync(tmpdir())

// ps points at a fixture file through /dev/..; no test writes a real terminal.
const stubBin = mkdtempSync(path.join(temporaryRoot, "gemini-progress-ps-"))
writeFileSync(path.join(stubBin, "ps"), '#!/bin/sh\necho "1 ..$PANE_TTY"\n')
chmodSync(path.join(stubBin, "ps"), 0o755)
after(() => rmSync(stubBin, { recursive: true, force: true }))

function replay(events) {
  return events.reduce((state, [name, event = {}]) => advanceProgress(state, name, event), {})
}

test("tool permission prompts wait until the model is asked again or the turn ends", () => {
  const permission = ["Notification", { notification_type: "ToolPermission" }]
  assert.equal(isWaiting(replay([["SessionStart"], ["BeforeAgent"], permission])), true)
  assert.equal(isWaiting(replay([["SessionStart"], ["BeforeAgent"], permission, ["BeforeModel"]])), false)
  assert.equal(isWaiting(replay([["SessionStart"], ["BeforeAgent"], permission, ["AfterAgent"]])), false)
  assert.equal(isWaiting(replay([["SessionStart"], ["Notification", { notification_type: "Other" }]])), false)
})

test("ask_user questions are counted and cleared with their turn", () => {
  const ask = ["BeforeTool", { tool_name: "ask_user" }]
  const answer = ["AfterTool", { tool_name: "ask_user" }]
  assert.equal(isWaiting(replay([["SessionStart"], ["BeforeAgent"], ask, ask, answer])), true)
  assert.equal(isWaiting(replay([["SessionStart"], ["BeforeAgent"], ask, ask, answer, answer])), false)
  assert.equal(isWaiting(replay([["SessionStart"], ["BeforeAgent"], answer, ask])), true)
  assert.equal(isWaiting(replay([["SessionStart"], ["BeforeAgent"], ask, ["BeforeAgent"]])), false)
  assert.equal(isWaiting(replay([["SessionStart"], ["BeforeAgent"], ask, ["AfterAgent"]])), false)
})

test("a session boundary resets the state and an ended session ignores later events", () => {
  const ended = replay([["SessionStart"], ["BeforeAgent"], ["BeforeTool", { tool_name: "ask_user" }], ["SessionEnd"]])
  assert.equal(isWaiting(ended), false)
  assert.equal(isWaiting(advanceProgress(ended, "BeforeTool", { tool_name: "ask_user" })), false)
  assert.equal(advanceProgress(ended, "SessionStart", {}).ended, false)
})

function fixture() {
  const dir = mkdtempSync(path.join(temporaryRoot, "gemini-progress-test-"))
  after(() => rmSync(dir, { recursive: true, force: true }))
  const tty = path.join(dir, "tty")
  const env = { ...process.env, PATH: stubBin + ":" + process.env.PATH, PANE_TTY: tty, TMPDIR: dir }
  function run(hook_event_name, extra = {}) {
    rmSync(tty, { force: true })
    const result = spawnSync(process.execPath, [script], {
      input: JSON.stringify({ session_id: "session-a", cwd: dir, hook_event_name, ...extra }),
      encoding: "utf8", env, timeout: 5000,
    })
    assert.equal(result.status, 0, result.stderr)
    assert.equal(result.stdout, "", "progress reports through the TTY, never stdout")
    assert.equal(result.stderr, "")
    return existsSync(tty) ? states[readFileSync(tty, "utf8")] : null
  }
  return { run }
}

test("the hook reports waits through the terminal and keeps state across processes", () => {
  const f = fixture()
  assert.equal(f.run("SessionStart", { source: "startup" }), "idle")
  assert.equal(f.run("BeforeAgent", { prompt: "hi" }), "idle")
  assert.equal(f.run("Notification", { notification_type: "ToolPermission", message: "Allow?" }), "waiting")
  assert.equal(f.run("BeforeTool", { tool_name: "read_file", tool_input: {} }), null, "other tools are ignored")
  assert.equal(f.run("BeforeModel"), "idle")
  assert.equal(f.run("BeforeTool", { tool_name: "ask_user", tool_input: {} }), "waiting")
  assert.equal(f.run("AfterAgent", { prompt: "hi", prompt_response: "done" }), "idle")
  assert.equal(f.run("PreCompress"), null, "unhandled events are ignored")
})

test("settings register the progress hook for exactly the events it handles", () => {
  const settings = JSON.parse(readFileSync(settingsPath, "utf8"))
  const registered = Object.entries(settings.hooks)
    .filter(([, groups]) => groups.some((group) => group.hooks.some((hook) => hook.command.includes("progress.mjs"))))
    .map(([name]) => name)
    .sort()
  assert.deepEqual(registered, [
    "AfterAgent", "AfterTool", "BeforeAgent", "BeforeModel", "BeforeTool", "Notification", "SessionEnd", "SessionStart",
  ])
  for (const name of ["BeforeTool", "AfterTool"]) {
    const group = settings.hooks[name].find((entry) => entry.hooks.some((hook) => hook.command.includes("progress.mjs")))
    assert.equal(group.matcher, "^ask_user$", name)
  }
})
