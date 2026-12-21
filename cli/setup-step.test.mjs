import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { describe, it } from 'node:test'

const helperPath = path.join(import.meta.dirname, '../setup/nix/bot/step.bash')
const repoHelperPath = path.join(import.meta.dirname, '../setup/nix/bot/repo.bash')
const kitRepoVersion = /^GHC_KIT_REPO_VERSION=(\S+)$/m.exec(fs.readFileSync(repoHelperPath, 'utf8'))?.[1] ?? ''
const ansiPattern = /\u001B\[[0-9;]*m/g
const bashExecutable = process.platform === 'win32'
  ? [
      process.env.APP_HOME_GIT && path.join(process.env.APP_HOME_GIT, 'bin/bash.exe'),
      'C:\\app\\git\\bin\\bash.exe',
      'C:\\Program Files\\Git\\bin\\bash.exe',
    ].find(candidate => candidate && fs.existsSync(candidate)) ?? 'bash'
  : 'bash'
/** @param {string} value */
function normalizeOutput(value) {
  return value.replaceAll('\r\n', '\n').trim()
}

/** @param {string} body */
function runStepScript(body) {
  const result = spawnSync(
    bashExecutable,
    [
      '--noprofile',
      '--norc',
      '-c',
      `source ${JSON.stringify(helperPath.replaceAll('\\', '/'))}\n${body}`,
    ],
    { encoding: 'utf8' },
  )
  return {
    status: result.status,
    rawOutput: normalizeOutput(result.stdout),
    output: normalizeOutput(result.stdout.replaceAll(ansiPattern, '')),
  }
}

/**
 * @param {string} filepath
 * @param {string} body
 */
function writeScript(filepath, body) {
  fs.mkdirSync(path.dirname(filepath), { recursive: true })
  fs.writeFileSync(filepath, `#!/usr/bin/env bash\n${body}\n`, { mode: 0o755 })
}

/**
 * Fake kit-repo: answers `--version`, otherwise logs its environment and arguments.
 *
 * @param {string} filepath
 * @param {string} version
 */
function writeKitRepo(filepath, version) {
  writeScript(filepath, String.raw`
if [ "$1" = --version ]; then printf 'kit-repo %s\n' '${version}'; exit 0; fi
printf 'XDG_CONFIG_HOME=%s\n%s\n' "$XDG_CONFIG_HOME" "$*" >>"$GHC_TEST_LOG"
exit "${'${GHC_TEST_SYNC_EXIT:-0}'}"`)
}

/**
 * Run the kit-repo helper in a temporary HOME with CARGO_HOME at `$HOME/cargo`. A fake `cargo`
 * copies a fake kit-repo into its `--root`; a kit-repo on PATH fails so that using it shows. A
 * fake `git` answers only `--version` and the `worktree list -z` probe, as Git 2.36 by default.
 *
 * @param {string} body
 * @param {Object} [options]
 * @param {string} [options.installs] - Version the fake `cargo install` provides
 * @param {string} [options.installed] - Version already in CARGO_HOME
 * @param {string} [options.git] - Version of the fake `git`; 2.34.1 rejects `-z`
 * @param {Record<string, string>} [options.env]
 */
function runRepoScript(body, { installs = kitRepoVersion, installed, git = '2.36.0', env = {} } = {}) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'ghc-kit-repo-'))
  try {
    const log = path.join(root, 'log')
    const stub = path.join(root, 'stub/kit-repo')
    fs.writeFileSync(log, '')
    writeKitRepo(stub, installs)
    if (installed !== undefined) writeKitRepo(path.join(root, 'cargo/bin/kit-repo'), installed)
    writeScript(path.join(root, 'path/kit-repo'), 'printf "PATH kit-repo\\n" >>"$GHC_TEST_LOG"; exit 99')
    writeScript(path.join(root, 'path/git'), String.raw`
case "$*" in
  --version) printf 'git version %s\n' '${git}' ;;
  *' worktree list --porcelain -z')
    if [ '${git}' = 2.34.1 ]; then printf 'error: unknown switch z\n' >&2; exit 129; fi ;;
  *) exit 1 ;;
esac`)
    writeScript(path.join(root, 'path/cargo'), String.raw`
printf 'cargo %s\n' "$*" >>"$GHC_TEST_LOG"
[ "${'${GHC_TEST_CARGO_EXIT:-0}'}" = 0 ] || exit "$GHC_TEST_CARGO_EXIT"
while [ "$#" -gt 0 ]; do
  if [ "$1" = --root ]; then mkdir -p "$2/bin" && cp "$GHC_TEST_STUB" "$2/bin/kit-repo"; fi
  shift
done`)
    const result = spawnSync(
      bashExecutable,
      ['--noprofile', '--norc', '-c', `source ${JSON.stringify(repoHelperPath)}\n${body}`],
      {
        encoding: 'utf8',
        env: {
          ...process.env,
          HOME: root,
          CARGO_HOME: path.join(root, 'cargo'),
          PATH: `${path.join(root, 'path')}${path.delimiter}${process.env.PATH}`,
          GHC_TEST_LOG: log,
          GHC_TEST_STUB: stub,
          ...env,
        },
      },
    )
    return {
      root,
      status: result.status,
      stdout: normalizeOutput(result.stdout.replaceAll(ansiPattern, '')),
      stderr: normalizeOutput(result.stderr),
      log: fs.readFileSync(log, 'utf8'),
    }
  } finally {
    fs.rmSync(root, { recursive: true, force: true })
  }
}

describe('bash setup step forest', () => {
  it('renders flat sections containing independent rounded trees', () => {
    const result = runStepScript(String.raw`
      ghc_section '' demo
      ghc_step '󰒓' alpha bash -c 'printf "\033[35mline one\033[0m\n\nline two\nstale\rcurrent\n"'
      ghc_step_skip '' beta 'not applicable'
      ghc_step_summary
    `)

    assert.equal(result.status, 0)
    assert.equal(result.output, [
      ' demo',
      '╭─ 󰒓 alpha',
      '│  line one',
      '│  line two',
      '│  current',
      '╰─ ✓ done',
      '',
      '╭─  beta',
      '╰─ ○ skipped — not applicable',
      '',
      ' summary',
      '╭─ 󰒓 setup',
      '╰─ ✓ all sections completed',
    ].join('\n'))
    assert.doesNotMatch(result.output, /[├└]/)
    assert.doesNotMatch(result.output, /●/)
    assert.doesNotMatch(result.output, /stale/)

    const railLines = result.rawOutput
      .split('\n')
      .filter(line => /[╭│╰]/.test(line.replaceAll(ansiPattern, '')))
    for (const line of railLines) assert.match(line, /^\u001B\[90m[╭│╰]/)
    assert.ok(result.rawOutput.includes(
      '\u001B[90m│\u001B[0m  \u001B[35mline one\u001B[0m',
    ))
    assert.ok(result.rawOutput.includes(
      '\u001B[90m╭─\u001B[0m \u001B[96m󰒓 alpha\u001B[0m',
    ))
  })

  it('collects optional failures with their section path', () => {
    const result = runStepScript(String.raw`
      ghc_section '' environment
      ghc_step_optional '' node bash -c 'printf "diagnostic\n"; exit 7'
      ghc_step_optional '' theme bash -c 'exit 8'
      ghc_step_summary
    `)

    assert.equal(result.status, 1)
    assert.equal(result.output, [
      ' environment',
      '╭─  node',
      '│  diagnostic',
      '╰─ ✗ failed (exit 7); continuing',
      '',
      '╭─  theme',
      '╰─ ✗ failed (exit 8); continuing',
      '',
      ' summary',
      '╭─ 󰒓 setup',
      '│  environment / node',
      '│  environment / theme',
      '╰─ ✗ completed with 2 failed steps',
    ].join('\n'))
  })

  it('aborts a required step with the original exit code', () => {
    const result = runStepScript(String.raw`
      ghc_section '' bootstrap
      ghc_step '' broken bash -c 'exit 23'
      printf 'unreachable\n'
    `)

    assert.equal(result.status, 23)
    assert.doesNotMatch(result.output, /unreachable/)
    assert.match(result.output, /╰─ ✗ failed \(exit 23\); aborting$/)
  })

  it('keeps environment mutations and clears the parent command cache', () => {
    const result = runStepScript(String.raw`
      set_marker() { marker=ready; }
      hash -p /stale/path/demo demo
      ghc_section '' bootstrap
      ghc_step_in_place '' environment set_marker
      test "$marker" = ready
      if hash -t demo >/dev/null 2>&1; then exit 91; fi
      ghc_step_summary
    `)

    assert.equal(result.status, 0)
    assert.match(result.output, /╰─ ✓ all sections completed$/)
  })

  it('installs kit-repo, then syncs worktrees outside the step wrapper', () => {
    for (const [relativePath, edition] of [
      ['../setup/nix/setup.bash', 'nix'],
      ['../setup/nix-remote/setup.bash', 'nix-remote'],
      ['../setup/osx/setup.bash', 'osx'],
    ]) {
      const content = fs.readFileSync(path.join(import.meta.dirname, relativePath), 'utf8')
      const lines = content.split('\n')
      const helper = lines.indexOf('source "$setup_nix/bot/repo.bash" || exit 1')
      const cargo = lines.findIndex(line => /^ghc_step "[^"]*" "cargo available" ghc_require cargo$/.test(line))
      const node = lines.findIndex(line => /^ghc_step "[^"]*" "node available" ghc_require node$/.test(line))
      const install = lines.findIndex(line => /^ghc_step "[^"]*" kit-repo ghc_install_kit_repo$/.test(line))
      const sync = lines.indexOf(`ghc_sync_worktrees "$repomain" ${edition} || exit $?`)
      assert.ok(helper >= 0 && helper < install, relativePath)
      assert.ok(cargo >= 0 && cargo < install, relativePath)
      assert.ok(install < sync, relativePath)
      // Worktree hooks run Node.
      assert.ok(node >= 0 && node < sync, relativePath)
      assert.doesNotMatch(content, /cli\/repo\.mjs|ghc_step[^\n]*local settings|\.config\/kit\b/)
    }
  })
})

describe('kit-repo setup inputs', () => {
  it('pins one release for the Unix and Windows setups', () => {
    assert.match(kitRepoVersion, /^\d+\.\d+\.\d+$/)
    const windows = fs.readFileSync(path.join(import.meta.dirname, '../setup/win/setup.ps1'), 'utf8')
    assert.equal(/^\$kitRepoVersion = "([^"]+)"$/m.exec(windows)?.[1], kitRepoVersion)
  })

  it('keeps the preset that replaces the user preset empty', () => {
    // Any option here would apply to every setup sync.
    const preset = JSON.parse(fs.readFileSync(path.join(import.meta.dirname, '../asset/kit-repo.preset.json'), 'utf8'))
    assert.deepEqual(preset, { version: 1, profiles: { default: { opts: {} } } })
  })
})

describe('bash kit-repo helper', { skip: process.platform === 'win32' && 'Unix-only helper' }, () => {

  it('installs the pinned version under CARGO_HOME once, then reuses it', () => {
    const result = runRepoScript('ghc_install_kit_repo && ghc_install_kit_repo')

    assert.equal(result.status, 0, result.stderr)
    assert.equal(result.log, `cargo install --locked --version =${kitRepoVersion} --root ${result.root}/cargo guanghechen-kit-repo\n`)
    assert.ok(result.stdout.includes(`kit-repo ${kitRepoVersion} is already installed (skipped)`))
  })

  it('replaces another installed version', () => {
    const result = runRepoScript('ghc_install_kit_repo', { installed: '0.2.10' })

    assert.equal(result.status, 0, result.stderr)
    assert.match(result.log, /^cargo install /)
  })

  it('never replaces a symlinked binary', () => {
    const result = runRepoScript(String.raw`
      mkdir -p "$CARGO_HOME/bin"
      ln -s "$HOME/dev/kit-repo" "$CARGO_HOME/bin/kit-repo"
      ghc_install_kit_repo
    `)

    assert.equal(result.status, 1)
    assert.equal(result.log, '')
    assert.match(result.stderr, /refusing to replace symlink: .*\/cargo\/bin\/kit-repo$/)
  })

  it('fails when Cargo fails or installs another version', () => {
    const failed = runRepoScript('ghc_install_kit_repo', { env: { GHC_TEST_CARGO_EXIT: '101' } })
    assert.equal(failed.status, 101)

    const mismatched = runRepoScript('ghc_install_kit_repo', { installs: '0.0.0' })
    assert.equal(mismatched.status, 1)
    assert.ok(mismatched.stderr.includes(`expected kit-repo ${kitRepoVersion} at ${mismatched.root}/cargo/bin/kit-repo, found: kit-repo 0.0.0`))
  })

  it('rejects a relative CARGO_HOME before running anything', () => {
    const result = runRepoScript(String.raw`
      ghc_install_kit_repo; printf 'install=%s\n' "$?"
      ghc_sync_worktrees "$HOME/.config/guanghechen" osx; printf 'sync=%s\n' "$?"
    `, { installed: kitRepoVersion, env: { CARGO_HOME: 'cargo' } })

    assert.equal(result.stdout, 'install=1\nsync=1')
    assert.equal(result.log, '')
    assert.match(result.stderr, /^CARGO_HOME must be an absolute path: cargo$/m)
  })

  it('stops before kit-repo when Git cannot list worktrees with -z', () => {
    const result = runRepoScript('ghc_sync_worktrees "$HOME/.config/guanghechen" osx', {
      installed: kitRepoVersion,
      git: '2.34.1',
    })

    assert.equal(result.status, 1)
    assert.equal(result.log, '')
    assert.equal(result.stderr, [
      'error: unknown switch z',
      'kit-repo needs Git 2.36 or later (git worktree list -z); found: git version 2.34.1',
    ].join('\n'))
  })

  it('syncs one edition from the checkout manifest and keeps its exit status', () => {
    const result = runRepoScript('ghc_sync_worktrees "$HOME/.config/guanghechen" nix-remote', {
      installed: kitRepoVersion,
      env: { XDG_CONFIG_HOME: '/elsewhere', GHC_TEST_SYNC_EXIT: '7' },
    })

    assert.equal(result.status, 7)
    assert.equal(result.log, [
      `XDG_CONFIG_HOME=${result.root}/.config`,
      [
        'sync',
        `--preset-file ${result.root}/.config/guanghechen/asset/kit-repo.preset.json`,
        `--config ${result.root}/.config/guanghechen/asset/repo.json`,
        '--edition nix-remote --in-edition-only',
      ].join(' '),
      '',
    ].join('\n'))
  })
})
