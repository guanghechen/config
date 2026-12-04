import { readFileSync, realpathSync } from "node:fs"
import path from "node:path"

const SAFE_ENV_TEMPLATE_PATTERN = /^\.env\.(?:example|sample|template)$/

// The Codex rules plus the secret stores that Claude's permissions deny.
export const SENSITIVE_PATTERNS = [
  /\.http_request$/,
  /\.http_response$/,
  /^\.env(?:$|\.)/,
  /^\.envrc$/,
  /^\.git-credentials$/,
  /^\.npmrc$/,
  /^auth\.json$/,
  /^credentials\.toml$/,
  /^\.credentials\.json$/,
]

export const SENSITIVE_PATHS = [
  /(?:^|[\\/])\.ssh(?:[\\/]|$)/,
  /(?:^|[\\/])\.credentials(?:[\\/]|$)/,
  /(?:^|[\\/])\.cargo[\\/]credentials$/,
  /(?:^|[\\/])gh[\\/]hosts\.yml$/,
  /(?:^|[\\/])local[\\/]config\.(?:fish|ps1)$/,
  /(?:^|[\\/])local[\\/]env\.[^/\\]+$/,
]

function matchesSensitivePath(filepath) {
  const normalized = process.platform === "win32" ? filepath.toLowerCase() : filepath
  const base = path.basename(normalized)
  if (SENSITIVE_PATHS.some((pattern) => pattern.test(normalized))) return true
  if (SAFE_ENV_TEMPLATE_PATTERN.test(base)) return false
  return SENSITIVE_PATTERNS.some((pattern) => pattern.test(base))
}

function resolveExistingParent(filepath) {
  const suffix = []
  let ancestor = filepath
  while (true) {
    try {
      return path.join(realpathSync.native(ancestor), ...suffix)
    } catch (error) {
      if (!["ENOENT", "ENOTDIR"].includes(error.code)) return null
      const parent = path.dirname(ancestor)
      if (parent === ancestor) return null
      suffix.unshift(path.basename(ancestor))
      ancestor = parent
    }
  }
}

export function isSensitiveFile(filepath, cwd = process.cwd()) {
  if (typeof filepath !== "string" || filepath.length === 0) return false
  if (matchesSensitivePath(path.resolve(cwd, filepath))) return true
  // Keep dot segments for realpath: a symlink followed by '..' must be resolved
  // by the filesystem before normalization. Missing leaves use their nearest
  // existing parent, so creating a file through a directory alias is checked.
  const absolute = path.isAbsolute(filepath) ? filepath : `${cwd}${path.sep}${filepath}`
  const resolved = resolveExistingParent(absolute)
  return resolved !== null && matchesSensitivePath(resolved)
}

/** Reads a BeforeTool event; malformed input is denied rather than waved through. */
export function readBeforeToolInput() {
  try {
    const input = JSON.parse(readFileSync(0, "utf-8"))
    if (!input || typeof input !== "object" || Array.isArray(input)) throw new Error()
    if (typeof input.tool_name !== "string") throw new Error()
    if (!input.tool_input || typeof input.tool_input !== "object") throw new Error()
    const cwd = input.cwd ?? process.cwd()
    if (typeof cwd !== "string" || !path.isAbsolute(cwd)) throw new Error()
    return { tool: input.tool_name, args: input.tool_input, cwd }
  } catch {
    deny("Cannot check this tool call: invalid hook input; expected tool_name, tool_input and an absolute cwd.")
    return null
  }
}

export function allow() {
  // Gemini CLI skips parsing when a hook prints nothing; any stderr text would be parsed instead.
}

export function deny(reason) {
  // `reason` goes back to the model as the tool error; `systemMessage` shows it to the user.
  console.log(JSON.stringify({ decision: "deny", reason, systemMessage: reason }))
}
