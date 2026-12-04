import assert from "node:assert/strict"
import { spawnSync } from "node:child_process"
import { mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import path from "node:path"
import { test } from "node:test"
import { fileURLToPath } from "node:url"
import { isSensitiveFile } from "../util.mjs"
import { findSensitiveShellPath } from "./bash-policy.mjs"

const hookDirectory = path.dirname(fileURLToPath(import.meta.url))

test("classifies credential files and exact env templates", () => {
  for (const filepath of [
    "/fixture/auth.json",
    "/fixture/.env",
    "/fixture/.env.local",
    "/fixture/.env.production",
    "/fixture/.env.example.local",
    "/fixture/.envrc",
    "/fixture/.git-credentials",
    "/fixture/.npmrc",
    "/fixture/credentials.toml",
    "/fixture/.credentials.json",
    "/fixture/.credentials/token",
    "/fixture/.cargo/credentials",
    "/fixture/gh/hosts.yml",
    "/fixture/request.http_request",
    "/fixture/response.http_response",
    "/fixture/.ssh/config",
    "/fixture/.ssh",
    "/fixture/local/env.fish",
    "/fixture/local/config.fish",
  ]) {
    assert.equal(isSensitiveFile(filepath), true, filepath)
  }

  for (const filepath of [
    "/fixture/.env.example",
    "/fixture/.env.sample",
    "/fixture/.env.template",
    "/fixture/auth.json.example",
    "/fixture/config.toml",
    "/fixture/hosts.yml",
    "/fixture/local/theme.json",
  ]) {
    assert.equal(isSensitiveFile(filepath), false, filepath)
  }
})

test("resolves relative paths and dot segments against the tool working directory", () => {
  for (const [filepath, cwd] of [
    ["config", "/fixture/.ssh"],
    ["config.fish", "/fixture/local"],
    ["local/./config.ps1", "/fixture"],
    ["local/nested/../env.fish", "/fixture"],
    [".env.template", "/fixture/.ssh"],
  ]) assert.equal(isSensitiveFile(filepath, cwd), true, `${cwd}: ${filepath}`)
  assert.equal(isSensitiveFile(".ssh/../README.md", "/fixture"), false)
})

test("checks symlinks and files that do not exist yet", (t) => {
  const root = mkdtempSync(path.join(tmpdir(), "gemini-sensitive-test-"))
  t.after(() => rmSync(root, { recursive: true, force: true }))
  mkdirSync(path.join(root, ".ssh"), { recursive: true })
  writeFileSync(path.join(root, ".ssh", "config"), "synthetic fixture")
  symlinkSync(path.join(root, ".ssh"), path.join(root, "keys"), "dir")
  symlinkSync(path.join(root, ".ssh", "config"), path.join(root, "notes.txt"))

  assert.equal(isSensitiveFile("keys/config", root), true)
  assert.equal(isSensitiveFile("keys/new-key", root), true)
  assert.equal(isSensitiveFile("notes.txt", root), true)
  assert.equal(isSensitiveFile("README.md", root), false)
})

test("shell checks literal reads, redirections and skips what it cannot parse", () => {
  assert.deepEqual(findSensitiveShellPath("cat .env", "/fixture"), { command: "cat", target: ".env" })
  assert.deepEqual(findSensitiveShellPath("head -n 5 ~/.ssh/id_ed25519", "/fixture")?.command, "head")
  assert.deepEqual(findSensitiveShellPath("wc -l < .npmrc", "/fixture"), { command: "redirection", target: ".npmrc" })
  assert.equal(findSensitiveShellPath("cat .env.example", "/fixture"), null)
  assert.equal(findSensitiveShellPath("cat README.md", "/fixture"), null)
  // Pipelines and expansions are skipped as a whole; the hooks reduce mistakes, not enforce isolation.
  assert.equal(findSensitiveShellPath("cat .env | head", "/fixture"), null)
  assert.equal(findSensitiveShellPath("cat $HOME/.env", "/fixture"), null)
})

function runHook(name, input) {
  const result = spawnSync(process.execPath, [path.join(hookDirectory, name)], {
    input: typeof input === "string" ? input : JSON.stringify(input),
    encoding: "utf8",
    timeout: 5000,
  })
  assert.equal(result.status, 0, result.stderr)
  assert.equal(result.stderr, "", "a hook must keep stderr empty: Gemini CLI parses it when stdout is empty")
  return result.stdout.trim() === "" ? null : JSON.parse(result.stdout)
}

const cwd = "/fixture/project"

test("file tool hook denies sensitive paths through every path argument", () => {
  for (const [tool_name, tool_input] of [
    ["read_file", { file_path: ".env" }],
    ["write_file", { file_path: "/fixture/project/.env.local", content: "x" }],
    ["replace", { file_path: ".git-credentials", old_string: "a", new_string: "b" }],
    ["read_many_files", { include: ["README.md", ".npmrc"] }],
    ["grep_search", { pattern: "key", dir_path: ".ssh" }],
    ["list_directory", { dir_path: "/fixture/.credentials" }],
  ]) {
    const output = runHook("pre-tool-use.mjs", { tool_name, tool_input, cwd })
    assert.equal(output?.decision, "deny", tool_name)
    assert.match(output.reason, /protected by hook policy/)
    assert.equal(output.systemMessage, output.reason)
  }

  for (const [tool_name, tool_input] of [
    ["read_file", { file_path: ".env.example" }],
    ["replace", { file_path: "src/main.rs", old_string: "a", new_string: "b" }],
    ["read_many_files", { include: ["**/*.md"] }],
    ["glob", { pattern: "*.rs" }],
    ["web_fetch", { prompt: "https://example.com/.env" }],
  ]) {
    assert.equal(runHook("pre-tool-use.mjs", { tool_name, tool_input, cwd }), null, tool_name)
  }
})

test("shell hook resolves dir_path and denies explicit sensitive inputs", () => {
  const deny = (tool_input) => runHook("pre-bash-sensitive.mjs", { tool_name: "run_shell_command", tool_input, cwd })
  assert.equal(deny({ command: "cat .env" })?.decision, "deny")
  assert.equal(deny({ command: "cat config", dir_path: "/fixture/.ssh" })?.decision, "deny")
  assert.equal(deny({ command: "cat README.md" }), null)
  assert.equal(deny({ command: 42 })?.decision, "deny")
})

test("both entry points deny malformed input instead of allowing it", () => {
  for (const name of ["pre-tool-use.mjs", "pre-bash-sensitive.mjs"]) {
    for (const input of ["not json", { tool_name: "read_file" }, { tool_name: "read_file", tool_input: {}, cwd: "relative" }]) {
      assert.equal(runHook(name, input)?.decision, "deny", `${name}: ${JSON.stringify(input)}`)
    }
  }
})

// Mirrors how Gemini CLI 0.71 reads a command hook result: stdout, else stderr; JSON is used as is,
// plain text maps to allow for exit 0 and 1 and to deny otherwise. Without text the tool runs.
function geminiDecision({ status, stdout, stderr }) {
  const text = stdout.trim() || stderr.trim()
  if (text === "") return null
  try {
    return JSON.parse(text).decision ?? null
  } catch {
    const code = status || 0
    return code === 0 || code === 1 ? "allow" : "deny"
  }
}

test("registered commands block the tool when the hook cannot run", (t) => {
  // Gemini CLI runs hook commands with `bash -c` outside Windows. A hook that exits with a code
  // other than 2, or exits 2 without output, lets the tool run, so a failure must become exit 2
  // with a reason.
  const settings = JSON.parse(readFileSync(path.join(hookDirectory, "../../settings.json"), "utf8"))
  const configDirectory = path.resolve(hookDirectory, "../..")
  const silentFailure = mkdtempSync(path.join(tmpdir(), "gemini-hook-failure-"))
  t.after(() => rmSync(silentFailure, { recursive: true, force: true }))
  mkdirSync(path.join(silentFailure, "script", "hook"), { recursive: true })
  for (const name of ["pre-tool-use.mjs", "pre-bash-sensitive.mjs"]) {
    writeFileSync(path.join(silentFailure, "script", "hook", name), "process.exit(1)\n")
  }

  const commands = settings.hooks.BeforeTool
    .flatMap((group) => group.hooks.map((hook) => hook.command))
    .filter((command) => /pre-(tool-use|bash-sensitive)\.mjs/.test(command))
  assert.equal(commands.length, 2)
  for (const command of commands) {
    const call = (target) => command.includes("pre-bash-sensitive.mjs")
      ? { tool_name: "run_shell_command", tool_input: { command: `cat ${target}` }, cwd }
      : { tool_name: "read_file", tool_input: { file_path: target }, cwd }
    const run = (configDir, target) => spawnSync("bash", ["-c", command], {
      input: JSON.stringify(call(target)),
      encoding: "utf8",
      env: { ...process.env, GEMINI_CONFIG_DIR: configDir },
      timeout: 5000,
    })
    for (const configDir of ["", "/nonexistent", silentFailure]) {
      const failed = run(configDir, "README.md")
      assert.equal(failed.status, 2, `${configDir}: ${command}`)
      assert.equal(geminiDecision(failed), "deny", `${configDir}: ${command}`)
    }
    const allowed = run(configDirectory, "README.md")
    assert.equal(allowed.status, 0, allowed.stderr)
    assert.equal(geminiDecision(allowed), null, command)
    assert.equal(geminiDecision(run(configDirectory, ".npmrc")), "deny", command)
  }
})
