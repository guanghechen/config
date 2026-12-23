import path from "node:path"

// Matched against each segment of a path: the file name and every parent directory.
const SENSITIVE_NAMES = [
  /\.http_request$/,
  /\.http_response$/,
  /^\.env/,
  /^\.git-credentials$/,
  /^\.credentials\.json$/,
  // Package registries keep auth tokens in these.
  /^\.npmrc$/,
  /^credentials\.toml$/,
]

// Sample and template env files carry placeholders only, so they stay readable outside
// protected directories. Mirrors the `!.env*.<kind>` carve-outs in settings.json.
const ENV_TEMPLATE = /^\.env.*\.(?:example|sample|template)$/

// Matched against the whole path: protected directories, and files whose names alone are too
// generic.
const SENSITIVE_PATHS = [
  /(?:^|[\\/])\.ssh(?:[\\/]|$)/,
  /(?:^|[\\/])\.credentials(?:[\\/]|$)/,
  // Azure CLI keeps its MSAL token cache here.
  /(?:^|[\\/])\.azure(?:[\\/]|$)/,
  /(?:^|[\\/])local[\\/]config\.(?:fish|ps1)$/,
  /(?:^|[\\/])local[\\/]env\.[^/\\]+$/,
  // GitHub CLI and legacy Cargo tokens.
  /(?:^|[\\/])gh[\\/]hosts\.yml$/,
  /(?:^|[\\/])\.cargo[\\/]credentials$/,
]

export function isSensitiveFile(filepath) {
  const normalized = filepath.replaceAll("\\", "/")
  const base = path.posix.basename(normalized)
  if (SENSITIVE_PATHS.some((p) => p.test(normalized))) return true

  // Keep descendants of protected directories blocked as well.
  const parents = normalized.split("/").slice(0, -1)
  if (parents.some((part) => SENSITIVE_NAMES.some((p) => p.test(part)))) return true

  if (ENV_TEMPLATE.test(base)) return false
  return SENSITIVE_NAMES.some((p) => p.test(base))
}

// Shell metacharacters, quotes and option joiners (`--file=x`, `curl -d @x`, `host:path`,
// `${HOME}/x`) end a command word.
const COMMAND_WORD_SEPARATORS = /[\s'"`;|&<>()=:@,${}]+/

// Returns the sensitive path a tool call names, if any: the path argument of a file tool, or any
// word of a shell command whatever command it belongs to, so wrappers, nested shells and
// redirections need no parsing. Words holding a backslash are regex patterns (`rg '\.env'`) and
// words starting with `!` are exclusion globs (`rg -g '!.env*'`); both name a path without
// opening it. Paths hidden in variables, command substitution, globs or generated strings are
// not followed: this catches accidental access, not deliberate evasion.
export function findSensitiveTarget(toolInput) {
  const paths = [toolInput?.file_path, toolInput?.notebook_path, toolInput?.path]
  const target = paths.find((p) => typeof p === "string" && isSensitiveFile(p))
  if (target !== undefined || typeof toolInput?.command !== "string") return target
  return toolInput.command
    .split(COMMAND_WORD_SEPARATORS)
    .find((word) => word && !word.includes("\\") && !word.startsWith("!") && isSensitiveFile(word))
}
