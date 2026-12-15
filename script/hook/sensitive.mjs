import path from "node:path"

export const SENSITIVE_PATTERNS = [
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

export const SENSITIVE_PATHS = [
  /(?:^|[\\/])\.ssh(?:[\\/]|$)/,
  /(?:^|[\\/])\.credentials(?:[\\/]|$)/,
  // Azure CLI keeps its MSAL token cache here.
  /(?:^|[\\/])\.azure(?:[\\/]|$)/,
  /(?:^|[\\/])local[\\/]config\.(?:fish|ps1)$/,
  /(?:^|[\\/])local[\\/]env\.[^/\\]+$/,
  // GitHub CLI and legacy Cargo tokens; their file names alone are too generic.
  /(?:^|[\\/])gh[\\/]hosts\.yml$/,
  /(?:^|[\\/])\.cargo[\\/]credentials$/,
]

export function isSensitiveFile(filepath) {
  const normalized = filepath.replaceAll("\\", "/")
  const base = path.posix.basename(normalized)
  if (SENSITIVE_PATHS.some((p) => p.test(normalized))) return true

  // Keep descendants of protected directories blocked as well.
  const parents = normalized.split("/").slice(0, -1)
  if (parents.some((part) => SENSITIVE_PATTERNS.some((p) => p.test(part)))) return true

  if (ENV_TEMPLATE.test(base)) return false
  return SENSITIVE_PATTERNS.some((p) => p.test(base))
}
