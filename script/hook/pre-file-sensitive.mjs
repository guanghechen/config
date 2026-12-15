#!/usr/bin/env node

/**
 * File-tool guardrail: deny when Read / Edit / Write / NotebookEdit / Grep targets a
 * sensitive path.
 *
 * Permission rules cannot express the env policy everywhere: a `!` rule carves templates out
 * of relative rules only, and those stop at the working directories, while `//` rules can name
 * known secret files but not "every .env* except templates". This hook applies the same
 * isSensitiveFile check as the Bash guard to any path.
 */

import { readFileSync } from "node:fs"
import { isSensitiveFile } from "./sensitive.mjs"
import { outputHook } from "./util.mjs"

const input = JSON.parse(readFileSync(0, "utf-8"))
const { file_path, notebook_path, path } = input.tool_input ?? {}
const target = file_path ?? notebook_path ?? path
if (typeof target === "string" && isSensitiveFile(target)) {
  outputHook(
    "PreToolUse",
    "deny",
    `Blocked: "${input.tool_name}" targeting sensitive path "${target}". Ask the user to handle this file.`,
  )
}
