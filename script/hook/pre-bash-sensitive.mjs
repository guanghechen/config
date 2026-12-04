#!/usr/bin/env node

// Guard a small set of literal, single-command file reads; see README.md.
import path from "node:path"
import { allow, deny, readBeforeToolInput } from "../util.mjs"
import { findSensitiveShellPath } from "./bash-policy.mjs"

const input = readBeforeToolInput()
if (!input) process.exit(0)
if (typeof input.args.command !== "string") {
  deny("Cannot check run_shell_command: tool_input.command must be a string.")
  process.exit(0)
}
// run_shell_command may name its own working directory, relative to the session cwd.
const cwd = typeof input.args.dir_path === "string"
  ? path.resolve(input.cwd, input.args.dir_path)
  : input.cwd
const hit = findSensitiveShellPath(input.args.command, cwd)

if (hit) {
  deny(
    `Blocked ${hit.command}: sensitive path "${hit.target}" is protected by hook policy. Use a non-sensitive template or redacted fixture for this task.`,
  )
} else {
  allow()
}
