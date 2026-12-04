#!/usr/bin/env node

import { createHash } from "node:crypto"
import { appendFileSync, mkdirSync, readFileSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { DatabaseSync } from "node:sqlite"
import { advanceProgress, isWaiting } from "./progress-state.mjs"
import { terminalTty } from "./tty.mjs"

// Report waits for the user as OSC 9;4 paused progress, which tmux captures as
// pane_pb_state, the same signal the Codex and Claude hooks send. One SQLite transaction
// covers the state update and the TTY report, so hooks that run together stay ordered.
//
// The state is approximate: an approval clears at the next model request or turn end,
// and a turn cancelled while waiting stays waiting until the next prompt or session
// boundary, as Gemini CLI has no interrupt hook.
const WAITING = "\x1b]9;4;4\x07"
const IDLE = "\x1b]9;4;0\x07"
const EVENTS = new Set([
  "SessionStart", "SessionEnd", "BeforeAgent", "AfterAgent", "BeforeModel",
  "Notification", "BeforeTool", "AfterTool",
])

main()

function main() {
  const event = readEvent()
  const name = event?.hook_event_name
  if (!EVENTS.has(name) || typeof event.session_id !== "string") return
  if ((name === "BeforeTool" || name === "AfterTool") && event.tool_name !== "ask_user") return

  // Resolve the terminal before taking the transaction lock: ps can take up to 2s.
  const tty = terminalTty()
  const dir = join(tmpdir(), "gemini-progress")
  let db
  try {
    mkdirSync(dir, { recursive: true, mode: 0o700 })
    const session = createHash("sha256").update(event.session_id).digest("hex")
    db = new DatabaseSync(join(dir, `${session}.sqlite`), { timeout: 1000 })
    db.exec("CREATE TABLE IF NOT EXISTS state (id INTEGER PRIMARY KEY CHECK (id = 1), value TEXT NOT NULL)")
    db.exec("BEGIN IMMEDIATE")
    const row = db.prepare("SELECT value FROM state WHERE id = 1").get()
    const state = row ? JSON.parse(row.value) : advanceProgress({}, "SessionStart", event)
    const next = advanceProgress(state, name, event)
    db.prepare("INSERT INTO state VALUES (1, ?) ON CONFLICT(id) DO UPDATE SET value = excluded.value")
      .run(JSON.stringify(next))
    if (tty) tryWrite(tty, isWaiting(next) ? WAITING : IDLE)
    db.exec("COMMIT")
  } catch (error) {
    // Progress is best effort: a failing hook would show in the session, while a lost
    // update costs only this event's report. Keep the reason for debugging.
    try {
      appendFileSync(join(dir, "error.log"), `${new Date().toISOString()} ${name}: ${error.message}\n`)
    } catch {}
  } finally {
    // Closing inside the transaction rolls it back.
    db?.close()
  }
}

function readEvent() {
  try {
    return JSON.parse(readFileSync(0, "utf-8"))
  } catch {
    return null
  }
}

function tryWrite(target, data) {
  try {
    writeFileSync(target, data)
  } catch {}
}
