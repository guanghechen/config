#!/usr/bin/env node

import { allow, deny, isSensitiveFile, readBeforeToolInput } from "../util.mjs"

// The paths each Gemini CLI file tool touches. read_many_files takes paths or globs; a
// glob is compared as written, so a pattern naming a secret file still matches. Grep and
// glob are checked by their search root, not by every file they would visit.
function toolPaths(tool, args) {
  switch (tool) {
    case "read_file":
    case "write_file":
    case "replace":
      return [args.file_path]
    case "read_many_files":
      return Array.isArray(args.include) ? args.include : []
    case "list_directory":
    case "glob":
    case "grep_search":
      return [args.dir_path]
    default:
      return []
  }
}

const input = readBeforeToolInput()
if (!input) process.exit(0)
const sensitivePath = toolPaths(input.tool, input.args)
  .find((filepath) => isSensitiveFile(filepath, input.cwd))

if (sensitivePath) {
  deny(
    `Sensitive path "${sensitivePath}" is protected by hook policy. Use a non-sensitive template or redacted fixture for this task.`,
  )
} else {
  allow()
}
