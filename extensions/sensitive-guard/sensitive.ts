import path from "node:path"

// Matched against every path segment, so descendants of a matching directory stay blocked.
const SENSITIVE_NAMES: readonly RegExp[] = [
  /\.http_request$/,
  /\.http_response$/,
  /^\.env/,
  /^\.git-credentials$/,
  /^\.credentials\.json$/,
  // Package registries keep auth tokens in these.
  /^\.npmrc$/,
  /^credentials\.toml$/,
]

// Env templates carry placeholders only, so they stay readable outside protected directories.
const READABLE_TEMPLATES: ReadonlySet<string> = new Set([".env.example"])

const SENSITIVE_PATHS: readonly RegExp[] = [
  /(?:^|\/)\.ssh(?:\/|$)/,
  /(?:^|\/)\.credentials(?:\/|$)/,
  /(?:^|\/)local\/config\.(?:fish|ps1)$/,
  /(?:^|\/)local\/env\.[^/]+$/,
  // GitHub CLI and legacy Cargo tokens; their file names alone are too generic.
  /(?:^|\/)gh\/hosts\.yml$/,
  /(?:^|\/)\.cargo\/credentials$/,
  // Pi's own credential stores (models, MCP servers), in the default agent dir or under XDG_CONFIG_HOME.
  /(?:^|\/)(?:pi|\.pi\/agent)\/(?:mcp-)?auth\.json$/,
]

/**
 * Whether reading `filepath` could expose a secret. Accepts POSIX or Windows separators;
 * the path is not resolved, so callers pass every spelling they want checked.
 */
export function isSensitiveFile(filepath: string): boolean {
  const normalized = filepath.replaceAll("\\", "/")
  if (SENSITIVE_PATHS.some((pattern) => pattern.test(normalized))) return true

  const segments = normalized.split("/")
  const base = segments.pop() ?? ""
  if (segments.some((part) => SENSITIVE_NAMES.some((pattern) => pattern.test(part)))) return true

  if (READABLE_TEMPLATES.has(base)) return false
  return SENSITIVE_NAMES.some((pattern) => pattern.test(base))
}

/**
 * Whether writing `filepath` must be refused: every sensitive file plus all `.env*` files,
 * since a template may be read but editing it is the user's call.
 */
export function isProtectedFromWrite(filepath: string): boolean {
  if (isSensitiveFile(filepath)) return true
  return path.posix.basename(filepath.replaceAll("\\", "/")).startsWith(".env")
}

/**
 * ripgrep exclusion that keeps content search away from sensitive files. Path-anchored
 * entries need `**` because bare names only match a single segment.
 */
export const SENSITIVE_SEARCH_EXCLUDE = `!{${[
  ".env*",
  ".git-credentials",
  ".credentials.json",
  ".npmrc",
  "credentials.toml",
  "*.http_request",
  "*.http_response",
  ".ssh",
  ".credentials",
  "**/local/config.fish",
  "**/local/config.ps1",
  "**/local/env.*",
  "**/gh/hosts.yml",
  "**/.cargo/credentials",
  "**/pi/auth.json",
  "**/pi/mcp-auth.json",
].join(",")}}`
