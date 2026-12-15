import path from "node:path"
import { isProtectedFromWrite, isSensitiveFile } from "./sensitive.ts"
import { findSensitiveCommand } from "./shell.ts"

const READ_TOOLS: ReadonlySet<string> = new Set(["read", "grep", "find", "ls"])
const WRITE_TOOLS: ReadonlySet<string> = new Set(["edit", "write"])

/**
 * Spellings of a tool's path argument that the guard checks: as given, `~`-expanded, and
 * absolute. Mirrors the built-in tools, which strip a leading `@` and expand `~`.
 */
export function pathSpellings(raw: string, cwd: string, home: string): string[] {
  const given = raw.startsWith("@") ? raw.slice(1) : raw
  const expanded = given === "~" || given.startsWith("~/") ? home + given.slice(1) : given
  return [...new Set([given, expanded, path.resolve(cwd, expanded)])]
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
