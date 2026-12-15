import path from "node:path"
import { fileURLToPath } from "node:url"
import { isProtectedFromWrite, isSensitiveFile } from "./sensitive.ts"
import { findSensitiveCommand } from "./shell.ts"

const READ_TOOLS: ReadonlySet<string> = new Set(["read", "grep", "find", "ls"])
const WRITE_TOOLS: ReadonlySet<string> = new Set(["edit", "write"])
const UNICODE_SPACES = /[\u00A0\u2000-\u200A\u202F\u205F\u3000]/g

/**
 * Spellings of a tool's path argument that the guard checks: as given and as the absolute
 * path the built-in tools open. Mirrors pi's `resolvePath`: Unicode spaces become plain ones,
 * a leading `@` is dropped, `~` expands and `file://` URLs are decoded.
 *
 * ```ts
 * pathSpellings("file:///p/%2Eenv", "/w", "/h") // ["file:///p/%2Eenv", "/p/.env"]
 * ```
 */
export function pathSpellings(raw: string, cwd: string, home: string): string[] {
  const spaced = raw.replace(UNICODE_SPACES, " ")
  const given = spaced.startsWith("@") ? spaced.slice(1) : spaced
  const expanded =
    given === "~"
      ? home
      : given.startsWith("~/")
        ? path.join(home, given.slice(2))
        : /^file:\/\//.test(given)
          ? fileUrlPath(given) ?? given
          : given
  return [...new Set([given, expanded, path.resolve(cwd, expanded)])]
}

// pi rejects the same URLs when it opens them, so an undecodable one names no file.
function fileUrlPath(url: string): string | undefined {
  try {
    return fileURLToPath(url)
  } catch {
    return undefined
  }
}

/**
 * Why a built-in tool call must be refused, or undefined to let it run. `spell` lists the
 * spellings of a path argument; the extension adds the symlink-resolved one.
 */
export function toolCallBlockReason(
  toolName: string,
  input: Readonly<Record<string, unknown>>,
  spell: (raw: string) => readonly string[],
): string | undefined {
  if (toolName === "bash") {
    if (typeof input.command !== "string") return undefined
    const hit = findSensitiveCommand(input.command)
    if (!hit) return undefined
    const verb = hit.access === "write" ? "writing" : "targeting"
    return `Blocked: "${hit.command}" ${verb} sensitive path "${hit.target}". Ask the user to handle this file.`
  }

  const isProtected = WRITE_TOOLS.has(toolName)
    ? isProtectedFromWrite
    : READ_TOOLS.has(toolName)
      ? isSensitiveFile
      : undefined
  if (!isProtected) return undefined

  // Search and listing tools default to the working directory when no path is given.
  const raw = typeof input.path === "string" ? input.path : "."
  if (!spell(raw).some(isProtected)) return undefined
  return `Blocked: ${toolName} on sensitive path "${raw}". Ask the user to handle this file.`
}
