import assert from "node:assert/strict"
import { spawnSync } from "node:child_process"
import { mkdtempSync, readFileSync, rmSync, symlinkSync } from "node:fs"
import { tmpdir } from "node:os"
import path from "node:path"
import test from "node:test"
import { fileURLToPath } from "node:url"

const script = fileURLToPath(new URL("pre-sensitive.mjs", import.meta.url))
const configDir = fileURLToPath(new URL("../../", import.meta.url))
const settings = JSON.parse(readFileSync(path.join(configDir, "settings.json"), "utf8"))
const [guardEntry] = settings.hooks.PreToolUse.filter((entry) =>
  entry.hooks.some((hook) => hook.command.includes("pre-sensitive.mjs")),
)
const envFiles = [
  ".env", ".env.local", ".env.production", ".env.prod", ".envrc", ".environment",
  ".env.example.local", ".env.sample.bak",
]
const envTemplates = [".env.example", ".env.sample", ".env.template", ".env.local.example"]

// Tool inputs are synthetic; the guard never executes or opens them.
function runGuard(toolName, toolInput) {
  const result = spawnSync(process.execPath, [script], {
    input: JSON.stringify({ tool_name: toolName, tool_input: toolInput }),
    encoding: "utf8",
    timeout: 5000,
  })
  assert.equal(result.status, 0, result.stderr)
  return result.stdout.trim() ? JSON.parse(result.stdout).hookSpecificOutput : undefined
}

test("the guard runs for shell and file tools", () => {
  for (const tool of ["Bash", "Monitor", "Read", "Edit", "Write", "NotebookEdit", "Grep", "Glob"]) {
    assert.match(tool, new RegExp(guardEntry.matcher), tool)
  }
})

test("the hook denies sensitive targets and stays silent otherwise", () => {
  for (const [tool, input] of [
    ["Bash", { command: "cat /synthetic/.env" }],
    ["Monitor", { command: "tail -f /synthetic/.ssh/config", description: "synthetic", timeout_ms: 1000 }],
    ["Read", { file_path: "/synthetic/.env.prod" }],
  ]) assert.equal(runGuard(tool, input)?.permissionDecision, "deny", tool)
  // Anything else gets no decision at all rather than a blanket approval.
  for (const [tool, input] of [
    ["Bash", { command: "git status" }],
    ["Monitor", { ws: { url: "wss://example.test" }, description: "synthetic", timeout_ms: 1000 }],
    ["Read", { file_path: "/synthetic/README.md" }],
  ]) assert.equal(runGuard(tool, input), undefined, tool)
})

test("Read and Edit rules name the credential files the guard protects", () => {
  // Claude Code matches `//` rules like gitignore, so `**` also crosses dot directories
  // such as ~/.config; node's matchesGlob does not, hence the literal rule check.
  for (const tool of ["Read", "Edit"]) {
    for (const glob of [
      ".credentials.json", ".npmrc", "gh/hosts.yml", ".cargo/credentials", "credentials.toml", ".azure/**",
    ]) assert.ok(settings.permissions.deny.includes(`${tool}(//**/${glob})`), `${tool}: ${glob}`)
  }
})

function deniedAnywhere(tool, name) {
  const prefix = `${tool}(//**/`
  return settings.permissions.deny.some(
    (rule) => rule.startsWith(prefix) && path.matchesGlob(name, rule.slice(prefix.length, -1)),
  )
}

// Mirrors Claude Code: a `!` rule carves its matches out of the relative rules listed before it,
// and never out of `//` rules, which are evaluated on their own.
function deniedInProject(tool, name) {
  let denied = false
  for (const rule of settings.permissions.deny) {
    if (!rule.startsWith(`${tool}(`) || rule.startsWith(`${tool}(//`)) continue
    const pattern = rule.slice(tool.length + 1, -1)
    if (pattern.startsWith("!")) {
      if (path.matchesGlob(name, pattern.slice(1))) denied = false
    } else if (path.matchesGlob(name, pattern)) {
      denied = true
    }
  }
  return denied || deniedAnywhere(tool, name)
}

test("Read and Edit rules block env files and leave sample and template files accessible", () => {
  for (const tool of ["Read", "Edit"]) {
    for (const name of envFiles) assert.equal(deniedInProject(tool, name), true, `${tool}: ${name}`)
    for (const name of [...envTemplates, "README.md", "config.mjs", "env.example"]) {
      assert.equal(deniedInProject(tool, name), false, `${tool}: ${name}`)
    }
    // Outside the project only `//` rules apply, so they must still cover the common secret names;
    // the file guard covers the rest.
    for (const name of [
      ".env", ".env.local", ".env.production.local", ".env.production",
      ".env.development", ".env.staging", ".env.test", ".envrc",
    ]) assert.equal(deniedAnywhere(tool, name), true, `${tool}: ${name}`)
    for (const name of envTemplates) assert.equal(deniedAnywhere(tool, name), false, `${tool}: ${name}`)
  }
})

test("the configured launcher uses CLAUDE_CONFIG_DIR and blocks load or input failures", () => {
  const hooks = settings.hooks.PreToolUse.flatMap((entry) => entry.hooks)
    .filter((hook) => hook.command.includes("pre-sensitive.mjs"))
  assert.equal(hooks.length, 1)
  const [hook] = hooks
  const temporaryDir = mkdtempSync(path.join(tmpdir(), "claude hook config "))
  try {
    symlinkSync(path.join(configDir, "script"), path.join(temporaryDir, "script"), "dir")
    const env = { ...process.env, CLAUDE_CONFIG_DIR: temporaryDir }
    delete env.XDG_CONFIG_HOME
    const run = (input, configPath = temporaryDir) => spawnSync("sh", ["-c", hook.command], {
      input,
      encoding: "utf8",
      env: { ...env, CLAUDE_CONFIG_DIR: configPath },
      timeout: 5000,
    })
    const valid = JSON.stringify({ tool_name: "Bash", tool_input: { command: "printf hello" } })
    const neutral = run(valid)
    assert.equal(neutral.status, 0, neutral.stderr)
    assert.equal(neutral.stdout, "")
    for (const failed of [run("{"), run(valid, path.join(temporaryDir, "missing"))]) {
      assert.equal(failed.status, 2, failed.stderr)
      assert.ok(failed.stderr.trim(), "the launcher should explain the failure")
    }
  } finally {
    rmSync(temporaryDir, { recursive: true, force: true })
  }
})
