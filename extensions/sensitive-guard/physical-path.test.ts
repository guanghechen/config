import assert from "node:assert/strict"
import { mkdirSync, mkdtempSync, realpathSync, rmSync, symlinkSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import path from "node:path"
import test from "node:test"
import { physicalPath } from "./physical-path.ts"
import { pathSpellings, toolCallBlockReason } from "./policy.ts"

function withTree(run: (root: string) => void): void {
  const root = realpathSync(mkdtempSync(path.join(tmpdir(), "pi-physical-path-")))
  try {
    run(root)
  } finally {
    rmSync(root, { recursive: true, force: true })
  }
}

test("existing files and links resolve to their real location", () => {
  withTree((root) => {
    writeFileSync(path.join(root, "a.txt"), "a")
    symlinkSync("a.txt", path.join(root, "link.txt"))
    assert.equal(physicalPath(path.join(root, "a.txt")), path.join(root, "a.txt"))
    assert.equal(physicalPath(path.join(root, "link.txt")), path.join(root, "a.txt"))
  })
})

test("missing files resolve through dangling links and linked directories", () => {
  withTree((root) => {
    symlinkSync(".env.local", path.join(root, "notes.txt"))
    assert.equal(physicalPath(path.join(root, "notes.txt")), path.join(root, ".env.local"))

    mkdirSync(path.join(root, "gh"))
    symlinkSync("gh", path.join(root, "notes"))
    assert.equal(physicalPath(path.join(root, "notes", "hosts.yml")), path.join(root, "gh", "hosts.yml"))

    assert.equal(physicalPath(path.join(root, "a", "b", "c.txt")), path.join(root, "a", "b", "c.txt"))
  })
})

test("link cycles end without a location", () => {
  withTree((root) => {
    symlinkSync("b", path.join(root, "a"))
    symlinkSync("a", path.join(root, "b"))
    assert.equal(physicalPath(path.join(root, "a")), undefined)
  })
})

test("writes through links to protected files are blocked", () => {
  withTree((root) => {
    symlinkSync(".env.local", path.join(root, "notes.txt"))
    mkdirSync(path.join(root, "config", "gh"), { recursive: true })
    symlinkSync(path.join("config", "gh"), path.join(root, "notes"))
    // Same composition as the extension: spellings plus the physical location.
    const spell = (raw: string): string[] => {
      const spellings = pathSpellings(raw, root, "/synthetic/home")
      const physical = physicalPath(spellings.at(-1) ?? raw)
      return physical === undefined ? spellings : [...spellings, physical]
    }
    assert.notEqual(toolCallBlockReason("write", { path: "notes.txt" }, spell), undefined)
    assert.notEqual(toolCallBlockReason("write", { path: "notes/hosts.yml" }, spell), undefined)
    assert.equal(toolCallBlockReason("write", { path: "notes/readme.md" }, spell), undefined)
  })
})
