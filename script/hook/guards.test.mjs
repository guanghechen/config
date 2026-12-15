import assert from "node:assert/strict"
import { spawnSync } from "node:child_process"
import { mkdtempSync, readFileSync, rmSync, symlinkSync } from "node:fs"
import { tmpdir } from "node:os"
import path from "node:path"
import test from "node:test"
import { fileURLToPath } from "node:url"
import { isSensitiveFile } from "./sensitive.mjs"

const configDir = fileURLToPath(new URL("../../", import.meta.url))
const settings = JSON.parse(readFileSync(path.join(configDir, "settings.json"), "utf8"))
const envFiles = [
  ".env", ".env.local", ".env.production", ".env.prod", ".envrc", ".environment",
  ".env.example.local", ".env.sample.bak",
]
const envTemplates = [".env.example", ".env.sample", ".env.template", ".env.local.example"]

function runGuard(script, toolName, toolInput) {
  // Commands and paths are synthetic input; the guard never executes or opens them.
  const result = spawnSync(process.execPath, [fileURLToPath(new URL(script, import.meta.url))], {
    input: JSON.stringify({ tool_name: toolName, tool_input: toolInput }),
    encoding: "utf8",
    timeout: 5000,
  })
  assert.equal(result.status, 0, result.stderr)
  return result.stdout.trim() ? JSON.parse(result.stdout).hookSpecificOutput : undefined
}

test("ordinary Bash and git commands do not receive blanket approval", () => {
  for (const command of ["printf hello", "git status", "git clean -fd", "git commit -m example"]) {
    assert.equal(runGuard("pre-bash-sensitive.mjs", "Bash", { command }), undefined, command)
  }
})

test("environment files are blocked except sample and template files", () => {
  for (const name of envFiles) {
    const file = `/synthetic/project/${name}`
    assert.equal(isSensitiveFile(file), true, file)
    assert.equal(runGuard("pre-bash-sensitive.mjs", "Bash", { command: `cat ${file}` }).permissionDecision, "deny")
  }
  for (const name of envTemplates) {
    const template = `/synthetic/project/${name}`
    assert.equal(isSensitiveFile(template), false, template)
    assert.equal(runGuard("pre-bash-sensitive.mjs", "Bash", { command: `cat ${template}` }), undefined, template)
  }
})

test("protected directories and other sensitive paths remain blocked", () => {
  for (const file of [
    "/synthetic/.ssh", "/synthetic/.credentials",
    "/synthetic/.ssh/.env.example", "/synthetic/.credentials/.env.sample",
    "/synthetic/.env.template/private.txt", "/synthetic/.env.local/.env.example",
    "/synthetic/local/env.example", "/synthetic/local/config.fish", "/synthetic/local/config.ps1",
    "/synthetic/.git-credentials", "/synthetic/request.http_request", "/synthetic/response.http_response",
    "C:\\synthetic\\.credentials\\.env.template", "C:\\synthetic\\.env.production",
  ]) assert.equal(isSensitiveFile(file), true, file)
  assert.equal(isSensitiveFile("C:\\synthetic\\.env.example"), false)
})

test("plaintext Claude credential store is blocked", () => {
  for (const file of ["/synthetic/.claude/.credentials.json", "C:\\synthetic\\.claude\\.credentials.json"]) {
    assert.equal(isSensitiveFile(file), true, file)
  }
  assert.equal(isSensitiveFile("/synthetic/credentials.json"), false)
  const command = "cat /synthetic/.claude/.credentials.json"
  assert.equal(runGuard("pre-bash-sensitive.mjs", "Bash", { command }).permissionDecision, "deny")
  for (const tool of ["Read", "Edit"]) {
    assert.ok(settings.permissions.deny.includes(`${tool}(//**/.credentials.json)`), tool)
  }
})

test("registry token files are blocked without catching look-alikes", () => {
  for (const file of [
    "/synthetic/home/.npmrc", "/synthetic/project/.npmrc", "~/.npmrc",
    "/synthetic/home/.config/gh/hosts.yml", "$HOME/.config/gh/hosts.yml",
    "/synthetic/home/.cargo/credentials.toml", "/synthetic/home/.cargo/credentials",
  ]) {
    assert.equal(isSensitiveFile(file), true, file)
    assert.equal(runGuard("pre-bash-sensitive.mjs", "Bash", { command: `cat ${file}` }).permissionDecision, "deny", file)
  }
  assert.equal(isSensitiveFile("C:\\synthetic\\.cargo\\credentials.toml"), true)
  for (const file of [
    "/synthetic/home/.config/gh/config.yml", "/synthetic/ansible/hosts.yml",
    "/synthetic/home/.cargo/config.toml", "/synthetic/project/src/credentials/index.ts",
  ]) assert.equal(isSensitiveFile(file), false, file)
  // Claude Code matches `//` rules like gitignore, so `**` also crosses dot directories
  // such as ~/.config; node's matchesGlob does not, hence the literal rule check.
  for (const tool of ["Read", "Edit"]) {
    for (const glob of [".npmrc", "gh/hosts.yml", ".cargo/credentials", "credentials.toml"]) {
      assert.ok(settings.permissions.deny.includes(`${tool}(//**/${glob})`), `${tool}: ${glob}`)
    }
  }
})

test("Azure CLI token cache is blocked without catching look-alikes", () => {
  for (const file of [
    "/synthetic/home/.azure", "/synthetic/home/.azure/msal_token_cache.json", "~/.azure/azureProfile.json",
    "C:\\synthetic\\.azure\\msal_token_cache.json",
  ]) assert.equal(isSensitiveFile(file), true, file)
  const command = "cat ~/.azure/msal_token_cache.json"
  assert.equal(runGuard("pre-bash-sensitive.mjs", "Bash", { command }).permissionDecision, "deny")
  for (const file of [
    "/synthetic/project/azure/main.bicep", "/synthetic/project/.azure-pipelines.yml",
  ]) assert.equal(isSensitiveFile(file), false, file)
  for (const tool of ["Read", "Edit"]) {
    assert.ok(settings.permissions.deny.includes(`${tool}(//**/.azure/**)`), tool)
  }
})

test("JSON and YAML processors cannot print sensitive files", () => {
  for (const command of [
    "jq . /synthetic/.claude/.credentials.json",
    "jq -r .token ~/.azure/msal_token_cache.json",
    "jq -n --rawfile s /synthetic/project/.env.local '$s'",
    "yq . /synthetic/home/.config/gh/hosts.yml",
  ]) {
    assert.equal(runGuard("pre-bash-sensitive.mjs", "Bash", { command }).permissionDecision, "deny", command)
  }
  for (const command of [
    "jq -r .name package.json",
    "yq '.services.web.environment' compose.yml",
    "jq . /synthetic/project/.env.example",
  ]) assert.equal(runGuard("pre-bash-sensitive.mjs", "Bash", { command }), undefined, command)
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

test("file tools are blocked from env files anywhere and may open sample and template files", () => {
  const guard = settings.hooks.PreToolUse.find((entry) =>
    entry.hooks.some((hook) => hook.command.includes("pre-file-sensitive.mjs")),
  )
  const tools = [
    ["Read", "file_path"], ["Edit", "file_path"], ["Write", "file_path"],
    ["NotebookEdit", "notebook_path"], ["Grep", "path"],
  ]
  for (const [tool, key] of tools) {
    assert.match(tool, new RegExp(guard.matcher))
    const run = (file) => runGuard("pre-file-sensitive.mjs", tool, { [key]: file })
    assert.equal(run("/synthetic/elsewhere/.env.prod").permissionDecision, "deny", tool)
    assert.equal(run("/synthetic/elsewhere/.env.sample"), undefined, tool)
  }
  for (const name of envFiles) {
    const file = `/synthetic/elsewhere/${name}`
    assert.equal(runGuard("pre-file-sensitive.mjs", "Read", { file_path: file }).permissionDecision, "deny", file)
  }
  for (const file of [
    ...envTemplates.map((name) => `/synthetic/elsewhere/${name}`),
    "/synthetic/elsewhere/README.md",
  ]) assert.equal(runGuard("pre-file-sensitive.mjs", "Read", { file_path: file }), undefined, file)
  assert.equal(runGuard("pre-file-sensitive.mjs", "Grep", { pattern: "token" }), undefined)
})

test("search patterns and glob option values are not mistaken for files", () => {
  for (const command of [
    "rg --fixed-strings .env.example README.md",
    "rg --fixed-strings .env.production README.md",
    "rg -e .env.production README.md",
    "rg --regexp=.env.production README.md",
    "rg -g .env.production pattern README.md",
    "rg --glob .env.production pattern README.md",
    "rg -C 3 .env.production README.md",
    "rg -- .env.production README.md",
    "rg -r .env.production pattern README.md",
    "rg README.md -e .env.production",
    "grep -E .env.production README.md",
    "grep -r --include .env.production pattern docs",
  ]) assert.equal(runGuard("pre-bash-sensitive.mjs", "Bash", { command }), undefined, command)
})

test("search file operands and files containing patterns remain protected", () => {
  for (const command of [
    "rg pattern /synthetic/.env.production",
    "rg -e pattern /synthetic/.env.production",
    "rg /synthetic/.env.production -e pattern",
    "rg -nepattern /synthetic/.env.production",
    "rg -g '*.ts' pattern /synthetic/.env.production",
    "rg -- pattern /synthetic/.env.production",
    "rg -f /synthetic/.env.production README.md",
    "rg -f/synthetic/.env.production README.md",
    "rg --file=/synthetic/.env.production README.md",
    "grep --exclude-from=/synthetic/.env.production pattern README.md",
    "grep -Er pattern /synthetic/.env.production",
    "env TASK_MODE=test timeout 5 rg pattern /synthetic/.env.production",
    "bash -c 'rg pattern /synthetic/.env.production'",
  ]) {
    assert.equal(runGuard("pre-bash-sensitive.mjs", "Bash", { command }).permissionDecision, "deny", command)
  }
})

test("quoted separators and shell wrappers do not hide sensitive operands", () => {
  for (const command of [
    'rg "API_KEY|SECRET" /synthetic/.env.production',
    "grep -E 'token|secret' /synthetic/.ssh/config",
    "awk -F= '{print $1; print $2}' /synthetic/.env.production",
    "sed 's/a/b/; s/c/d/' /synthetic/.env.production",
    'bash -lc "cat /synthetic/.env.production"',
    'sh -ec "cat /synthetic/.env.production"',
    'bash -c -l "cat /synthetic/.env.production"',
    'bash -eo pipefail -c "cat /synthetic/.env.production"',
    `bash -lc "rg 'A|B' /synthetic/.env.production"`,
    'eval "cat /synthetic/.env.production"',
    "exec cat /synthetic/.env.production",
    "command cat /synthetic/.env.production",
    "builtin source /synthetic/.env.production",
    "watch -n 1 cat /synthetic/.env.production",
  ]) {
    assert.equal(runGuard("pre-bash-sensitive.mjs", "Bash", { command }).permissionDecision, "deny", command)
  }
  for (const command of [
    'rg "API_KEY|SECRET" README.md',
    "awk '{print $1; print $2}' data.txt",
    'bash -lc "npm test"',
    "command -v node",
  ]) assert.equal(runGuard("pre-bash-sensitive.mjs", "Bash", { command }), undefined, command)
})

test("configured policy launchers use CLAUDE_CONFIG_DIR and block load or input failures", () => {
  const temporaryDir = mkdtempSync(path.join(tmpdir(), "claude hook config "))
  try {
    symlinkSync(path.join(configDir, "script"), path.join(temporaryDir, "script"), "dir")
    const env = { ...process.env, CLAUDE_CONFIG_DIR: temporaryDir }
    delete env.XDG_CONFIG_HOME
    const neutralInputs = {
      "pre-bash-sensitive.mjs": { tool_name: "Bash", tool_input: { command: "printf hello" } },
      "pre-file-sensitive.mjs": { tool_name: "Read", tool_input: { file_path: "/synthetic/README.md" } },
    }
    for (const [script, neutralInput] of Object.entries(neutralInputs)) {
      const hooks = settings.hooks.PreToolUse.flatMap((entry) => entry.hooks)
        .filter((hook) => hook.command.includes(script))
      assert.equal(hooks.length, 1, script)
      for (const hook of hooks) {
        const run = (input, configPath = temporaryDir) => spawnSync("sh", ["-c", hook.command], {
          input,
          encoding: "utf8",
          env: { ...env, CLAUDE_CONFIG_DIR: configPath },
          timeout: 5000,
        })
        const valid = JSON.stringify(neutralInput)
        const neutral = run(valid)
        assert.equal(neutral.status, 0, neutral.stderr)
        assert.equal(neutral.stdout, "")
        for (const failed of [run("{"), run(valid, path.join(temporaryDir, "missing"))]) {
          assert.equal(failed.status, 2, failed.stderr)
          assert.ok(failed.stderr.trim(), "the launcher should explain the failure")
        }
      }
    }
  } finally {
    rmSync(temporaryDir, { recursive: true, force: true })
  }
})
