import assert from "node:assert/strict"
import { execFileSync } from "node:child_process"
import { mkdtempSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import path from "node:path"
import test from "node:test"
import type { IGitStatus } from "./git.ts"
import { gitOperation, parseGitStatus, renderGitIndicators } from "./git.ts"

const plain = (_role: string, text: string): string => text
const clean: IGitStatus = parseGitStatus("# branch.oid abc\n# branch.head main\n")

test("a clean, synced tree has a branch and no indicators", () => {
  assert.equal(clean.branch, "main")
  assert.equal(renderGitIndicators(clean, undefined, plain), "")
})

test("a detached HEAD shows its short object id", () => {
  const status = parseGitStatus("# branch.oid 0123456789abcdef\n# branch.head (detached)\n")
  assert.equal(status.branch, "@0123456")
})

test("porcelain v2 headers and entries are counted by side", () => {
  const status = parseGitStatus([
    "# branch.oid 0123",
    "# branch.head main",
    "# branch.upstream origin/main",
    "# branch.ab +2 -1",
    "# stash 3",
    "1 M. N... 100644 100644 100644 a a src/staged.ts",
    "1 .M N... 100644 100644 100644 a a src/unstaged.ts",
    "1 MM N... 100644 100644 100644 a a src/both.ts",
    "1 A. N... 000000 100644 100644 0 a src/new.ts",
    "1 .D N... 100644 100644 000000 a a src/gone.ts",
    "2 R. N... 100644 100644 100644 a a R100 src/to.ts\tsrc/from.ts",
    "u UU N... 100644 100644 100644 100644 a b c src/conflict.ts",
    "? notes.md",
    "? tmp/",
    "",
  ].join("\n"))
  assert.deepEqual(status, {
    branch: "main",
    ahead: 2,
    behind: 1,
    stash: 3,
    conflicts: 1,
    untracked: 2,
    staged: { modified: 2, added: 1, deleted: 0, renamed: 1 },
    unstaged: { modified: 2, added: 0, deleted: 1, renamed: 0 },
  })
  assert.equal(renderGitIndicators(status, "rebase", plain), "⚡rebase✖1↑2↓1⚑3●2+1→1●2−1?2")
})

test("each indicator carries the role the statusline colors it by", () => {
  const status = { ...clean, ahead: 1, behind: 2, untracked: 1, staged: { ...clean.staged, added: 1 } }
  const tagged = renderGitIndicators(status, "merge", (role, text) => `<${role}>${text}`)
  assert.equal(tagged, "<operation>⚡merge<ahead>↑1<behind>↓2<staged>+1<untracked>?1")
})

test("the in-progress operation follows git's marker files", () => {
  assert.equal(gitOperation(() => false), undefined)
  assert.equal(gitOperation((name) => name === "rebase-apply"), "rebase")
  assert.equal(gitOperation((name) => name === "CHERRY_PICK_HEAD"), "pick")
})

test("the parser agrees with real git output", (t) => {
  const root = mkdtempSync(path.join(tmpdir(), "pi-statusline-git-"))
  // Isolated from the user's global hooks, signing and identity.
  const git = (...args: string[]): string =>
    execFileSync("git", [
      "-c", "user.name=t", "-c", "user.email=t@example.invalid",
      "-c", "core.hooksPath=/dev/null", "-c", "commit.gpgsign=false",
      ...args,
    ], { cwd: root, encoding: "utf8" })
  try {
    try {
      git("init", "-q", "-b", "main")
    } catch {
      return t.skip("git is not usable here")
    }
    writeFileSync(path.join(root, "a.txt"), "a\n")
    writeFileSync(path.join(root, "b.txt"), "b\n")
    git("add", ".")
    git("commit", "-q", "-m", "init")
    writeFileSync(path.join(root, "a.txt"), "changed\n")
    writeFileSync(path.join(root, "c.txt"), "c\n")
    git("add", "c.txt")
    rmSync(path.join(root, "b.txt"))
    writeFileSync(path.join(root, "d.txt"), "d\n")

    const status = parseGitStatus(git("status", "--porcelain=v2", "--branch", "--show-stash", "-unormal"))
    assert.equal(status.branch, "main")
    assert.equal(status.untracked, 1)
    assert.deepEqual(status.staged, { modified: 0, added: 1, deleted: 0, renamed: 0 })
    assert.deepEqual(status.unstaged, { modified: 1, added: 0, deleted: 1, renamed: 0 })

    git("checkout", "-q", "--detach")
    assert.match(parseGitStatus(git("status", "--porcelain=v2", "--branch")).branch, /^@[0-9a-f]{7}$/)
  } finally {
    rmSync(root, { recursive: true, force: true })
  }
})
