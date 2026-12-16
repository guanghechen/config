// Run with: node --test rust/ghc-tmux-status/tests/build.test.mjs
import assert from "node:assert/strict"
import { spawnSync } from "node:child_process"
import {
  chmodSync,
  closeSync,
  fstatSync,
  mkdirSync,
  mkdtempSync,
  openSync,
  readFileSync,
  readdirSync,
  rmSync,
  statSync,
  symlinkSync,
  writeFileSync,
} from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import test from "node:test"
import { fileURLToPath } from "node:url"

import {
  rendererFile,
  rendererInputs,
  replaceBusyFile,
  replaceFileIfChanged,
  verifyRenderer,
} from "../../../script/build.mjs"

function withTempDir(fn) {
  const dir = mkdtempSync(join(tmpdir(), "tmux-build-test-"))
  try {
    fn(dir)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
}

function writeRenderer(filepath, body) {
  writeFileSync(filepath, `#!/bin/sh\n${body}\n`)
  chmodSync(filepath, 0o755)
}

test("build.mjs runs its CLI when invoked through a symlinked directory", () => {
  withTempDir((dir) => {
    const link = join(dir, "script")
    symlinkSync(fileURLToPath(new URL("../../../script/", import.meta.url)), link)

    // An unknown option fails only if the CLI ran; a skipped main exits 0 silently.
    const result = spawnSync(process.execPath, [join(link, "build.mjs"), "--bogus"], { encoding: "utf8" })
    assert.equal(result.status, 1)
    assert.match(result.stderr, /bogus/)
  })
})

test("verifyRenderer accepts a build that runs and prints the renderer's usage", () => {
  withTempDir((dir) => {
    const renderer = join(dir, "renderer")
    writeRenderer(renderer, '[ "$1" = help ] && echo "ghc-tmux-status"')

    verifyRenderer(renderer)
  })
})

test("verifyRenderer rejects a binary that is not the renderer", () => {
  withTempDir((dir) => {
    const renderer = join(dir, "renderer")
    writeRenderer(renderer, "echo something-else")

    assert.throws(() => verifyRenderer(renderer), /is not the status renderer: its help reads "something-else"/)
  })
})

test("verifyRenderer rejects a build that cannot run", () => {
  withTempDir((dir) => {
    const renderer = join(dir, "killed renderer")
    writeRenderer(renderer, 'echo "killed by the system" >&2; exit 137')

    assert.throws(() => verifyRenderer(renderer), (error) => {
      assert.equal(error.exitCode, 137)
      assert.match(error.message, /killed renderer/)
      assert.match(error.message, /killed by the system/)
      return true
    })
  })
})

test("rendererInputs covers the crate but not its build output", () => {
  withTempDir((dir) => {
    const crate = join(dir, "rust", "ghc-tmux-status")
    mkdirSync(join(crate, "src"), { recursive: true })
    mkdirSync(join(crate, "target", "release"), { recursive: true })
    mkdirSync(join(dir, "script"))
    writeFileSync(join(crate, "src", "main.rs"), "fn main() {}\n")
    writeFileSync(join(dir, "script", "load-theme.sh"), "")

    const inputs = rendererInputs(dir)
    assert.deepEqual(Object.keys(inputs.files), ["rust/ghc-tmux-status/src/main.rs"])

    writeFileSync(join(crate, "target", "release", "ghc-tmux-status"), "artifact")
    assert.equal(rendererInputs(dir).sha256, inputs.sha256)

    writeFileSync(join(crate, "src", "main.rs"), "fn main() { }\n")
    assert.notEqual(rendererInputs(dir).sha256, inputs.sha256)
  })
})

test("replaceFileIfChanged preserves the inode held by a running process", () => {
  withTempDir((dir) => {
    const source = join(dir, "source")
    const destination = join(dir, "destination")
    writeFileSync(source, "new artifact")
    writeFileSync(destination, "running artifact")

    const running = openSync(destination, "r")
    try {
      const runningInode = fstatSync(running).ino
      assert.equal(replaceFileIfChanged(source, destination), true)

      assert.equal(readFileSync(destination, "utf8"), "new artifact")
      assert.notEqual(statSync(destination).ino, runningInode)
      assert.equal(readFileSync(running, "utf8"), "running artifact")
    } finally {
      closeSync(running)
    }
  })
})

test("replaceFileIfChanged keeps the executable mode", () => {
  withTempDir((dir) => {
    const source = join(dir, "source")
    const destination = join(dir, "destination")
    writeRenderer(source, "exit 0")

    assert.equal(replaceFileIfChanged(source, destination), true)
    assert.equal(statSync(destination).mode & 0o777, 0o755)
  })
})

test("replaceFileIfChanged skips an identical destination", () => {
  withTempDir((dir) => {
    const source = join(dir, "source")
    const destination = join(dir, "destination")
    writeFileSync(source, "same artifact")
    writeFileSync(destination, "same artifact")

    const destinationInode = statSync(destination).ino
    assert.equal(replaceFileIfChanged(source, destination), false)
    assert.equal(statSync(destination).ino, destinationInode)
    assert.deepEqual(readdirSync(dir).sort(), ["destination", "source"])
  })
})

test("replaceFileIfChanged replaces an identical destination when forced", () => {
  withTempDir((dir) => {
    const source = join(dir, "source")
    const destination = join(dir, "destination")
    writeFileSync(source, "same artifact")
    writeFileSync(destination, "same artifact")

    const destinationInode = statSync(destination).ino
    assert.equal(replaceFileIfChanged(source, destination, { force: true }), true)
    assert.notEqual(statSync(destination).ino, destinationInode)
    assert.deepEqual(readdirSync(dir).sort(), ["destination", "source"])
  })
})

test("replaceFileIfChanged removes its temporary file when replacement fails", () => {
  withTempDir((dir) => {
    const source = join(dir, "source")
    const destination = join(dir, "destination")
    writeFileSync(source, "new artifact")
    mkdirSync(destination)

    assert.throws(() => replaceFileIfChanged(source, destination))
    assert.deepEqual(readdirSync(dir).sort(), ["destination", "source"])
  })
})

test("replaceFileIfChanged removes only the builds an earlier deploy moved aside", () => {
  withTempDir((dir) => {
    const source = join(dir, "source")
    const destination = join(dir, "destination")
    writeFileSync(source, "same artifact")
    writeFileSync(destination, "same artifact")
    writeFileSync(join(dir, "destination.0b9e8c2e-5d3b-4f0a-9c61-6f1d2b7a4e10.old"), "old artifact")
    writeFileSync(join(dir, "destination.old"), "user backup")
    writeFileSync(join(dir, "destination.2026-12-01.old"), "user backup")
    writeFileSync(join(dir, "destination.build.json"), "{}")

    assert.equal(replaceFileIfChanged(source, destination), false)
    assert.deepEqual(readdirSync(dir).sort(), [
      "destination",
      "destination.2026-12-01.old",
      "destination.build.json",
      "destination.old",
      "source",
    ])
  })
})

test(
  "replaceFileIfChanged keeps a moved-aside build it cannot remove yet",
  { skip: process.getuid?.() === 0 && "root ignores directory permissions" },
  () => {
    withTempDir((dir) => {
      const source = join(dir, "source")
      const destination = join(dir, "destination")
      const aside = join(dir, "destination.0b9e8c2e-5d3b-4f0a-9c61-6f1d2b7a4e10.old")
      writeFileSync(source, "same artifact")
      writeFileSync(destination, "same artifact")
      writeFileSync(aside, "running artifact")

      // A read-only directory fails the removal with EACCES, as a running exe does on Windows.
      chmodSync(dir, 0o555)
      try {
        assert.equal(replaceFileIfChanged(source, destination), false)
        assert.equal(readFileSync(aside, "utf8"), "running artifact")
      } finally {
        chmodSync(dir, 0o755)
      }
    })
  },
)

test("replaceBusyFile moves the destination aside for the new file", () => {
  withTempDir((dir) => {
    const temporary = join(dir, "destination.tmp")
    const destination = join(dir, "destination")
    writeFileSync(temporary, "new artifact")
    writeFileSync(destination, "running artifact")

    replaceBusyFile(temporary, destination)
    assert.equal(readFileSync(destination, "utf8"), "new artifact")
    assert.deepEqual(readdirSync(dir), ["destination"])
  })
})

test("replaceBusyFile restores the destination when the new file cannot move in", () => {
  withTempDir((dir) => {
    const destination = join(dir, "destination")
    writeFileSync(destination, "running artifact")

    assert.throws(() => replaceBusyFile(join(dir, "missing.tmp"), destination), { code: "ENOENT" })
    assert.equal(readFileSync(destination, "utf8"), "running artifact")
    assert.deepEqual(readdirSync(dir), ["destination"])
  })
})

test("rendererFile names the Windows build with .exe", () => {
  assert.equal(rendererFile("win32"), "ghc-tmux-status.exe")
  assert.equal(rendererFile("linux"), "ghc-tmux-status")
  assert.equal(rendererFile("darwin"), "ghc-tmux-status")
})
