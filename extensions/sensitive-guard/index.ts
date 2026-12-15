import { homedir } from "node:os"
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent"
import { physicalPath } from "./physical-path.ts"
import { pathSpellings, toolCallBlockReason } from "./policy.ts"
import { SENSITIVE_SEARCH_EXCLUDE } from "./sensitive.ts"

/**
 * Refuse built-in tool calls that would read or write secrets: `.env*`, SSH keys, registry
 * tokens, credential stores. Mirrors the user's Claude Code deny rules and Bash hook.
 */
export default function (pi: ExtensionAPI): void {
  pi.on("tool_call", (event, ctx) => {
    const input = event.input as Record<string, unknown>
    const reason = toolCallBlockReason(event.toolName, input, (raw) => {
      const spellings = pathSpellings(raw, ctx.cwd, homedir())
      // A symlink such as `notes -> .env` hides the target behind an innocent name.
      const physical = physicalPath(spellings.at(-1) ?? raw)
      return physical === undefined ? spellings : [...spellings, physical]
    })

    if (reason) {
      if (ctx.hasUI) ctx.ui.notify(reason, "warning")
      return { block: true, reason }
    }

    // The grep tool passes --hidden, so a directory search would print a non-ignored `.env`.
    // A caller-supplied glob is left alone: the tool accepts only one.
    if (event.toolName === "grep" && input.glob === undefined) input.glob = SENSITIVE_SEARCH_EXCLUDE
    return undefined
  })
}
