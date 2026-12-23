#!/usr/bin/env node

/**
 * PreToolUse guardrail: deny a file or shell tool call that names a sensitive path (see
 * findSensitiveTarget).
 *
 * Permission rules cannot express this policy: shell commands bypass Read / Edit rules, a `!`
 * rule carves templates out of relative rules only and those stop at the working directories,
 * and `//` rules can name known secret files but not "every .env* except templates".
 */

import { readFileSync } from "node:fs"
import { findSensitiveTarget } from "./sensitive.mjs"
import { outputHook } from "./util.mjs"

const input = JSON.parse(readFileSync(0, "utf-8"))
const target = findSensitiveTarget(input.tool_input)
if (target !== undefined) {
  outputHook(
    "PreToolUse",
    "deny",
    `Blocked: "${input.tool_name}" targeting sensitive path "${target}". Ask the user to handle this file.`,
  )
}
