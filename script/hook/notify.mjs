#!/usr/bin/env node

import { writeFileSync } from "node:fs"
import { sessionTty } from "../lib/tty.mjs"

const BEL = "\x07"

// Emit a bare BEL and let the chain decide whether to surface a desktop notification.
// Inside tmux the BEL lands on this pane's pty; tmux's monitor-bell captures it and
// forwards it to the outer terminal, whose own focus handling decides whether to pop
// (e.g. Ghostty with bell-features=system notifies only while unfocused). Outside tmux it
// lands on the terminal Claude runs in. We make no focus decision and carry no payload
// here -- that authority belongs to the terminal.
const tty = sessionTty()
if (!tty) {
  process.stderr.write("notify: this session has no terminal to ring\n")
} else {
  try {
    writeFileSync(tty, BEL)
  } catch (error) {
    process.stderr.write(`notify: cannot ring ${tty}: ${error.message}\n`)
  }
}
