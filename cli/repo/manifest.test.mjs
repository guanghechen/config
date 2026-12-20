import assert from 'node:assert/strict'
import path from 'node:path'
import { describe, it } from 'node:test'
import { parseRepoManifest, selectRepoWorktrees } from '#cli/repo/manifest'

const HOME = path.resolve('/home/user')
const XDG_CONFIG_HOME = path.join(HOME, '.config')
const VARS = { HOME, XDG_CONFIG_HOME }
const REMOTE = 'https://github.com/guanghechen/config.git'
const MAIN = { branch: 'guanghechen', editions: ['nix', 'nix-remote', 'osx', 'win'] }

/**
 * A manifest in the kit-repo format with one repository; `repo` overrides its fields.
 *
 * @param {Record<string, unknown>[]} branches
 * @param {Record<string, unknown>} [repo]
 * @returns {string}
 */
function manifestText(branches, repo = {}) {
  return JSON.stringify({
    $schema: '../../kit/repo/schema/config.schema.json',
    repos: [
      {
        name: 'config',
        worktree: { remote: REMOTE, template: '${XDG_CONFIG_HOME}/${BRANCH}', main: 'guanghechen' },
        branches: [MAIN, ...branches],
        ...repo,
      },
    ],
  })
}

describe('parseRepoManifest', () => {
  it('reads the repository, branches, locations, and hooks, listing every step', () => {
    const manifest = parseRepoManifest(manifestText([
      { branch: 'gemini', editions: ['osx'], location: '${HOME}/.gemini' },
      { branch: 'nvim', editions: ['nix'], on: { changed: { steps: 'make --force' }, synced: { steps: 'make' } } },
      { branch: 'tmux', editions: ['nix'], on: { changed: { steps: [{ cwd: 'rust/status', run: 'cargo build' }, 'echo'] } } },
    ]))

    assert.equal(manifest.remote, REMOTE)
    assert.equal(manifest.main, 'guanghechen')
    assert.equal(manifest.template, '${XDG_CONFIG_HOME}/${BRANCH}')
    assert.deepEqual(manifest.branches, [
      { ...MAIN, location: undefined, on: { changed: [], synced: [] } },
      { branch: 'gemini', editions: ['osx'], location: '${HOME}/.gemini', on: { changed: [], synced: [] } },
      { branch: 'nvim', editions: ['nix'], location: undefined, on: { changed: ['make --force'], synced: ['make'] } },
      {
        branch: 'tmux',
        editions: ['nix'],
        location: undefined,
        on: { changed: [{ cwd: 'rust/status', run: 'cargo build' }, 'echo'], synced: [] },
      },
    ])
  })

  it('rejects malformed manifests and kit-repo features this tool does not implement', () => {
    const branch = { branch: 'a', editions: ['nix'] }
    /** @type {Array<[string, RegExp]>} */
    const cases = [
      ['{', /manifest is not JSON/],
      [JSON.stringify({ repos: [], extra: 1 }), /manifest has unsupported field extra/],
      [JSON.stringify({ $schema: 1, repos: [] }), /\$schema must be a non-empty string/],
      [JSON.stringify({ repos: [] }), /repos must hold exactly one repository/],
      [JSON.stringify({ repos: [{}, {}] }), /repos must hold exactly one repository/],
      [manifestText([], { remote: REMOTE }), /repos\[0\] has unsupported field remote/],
      [manifestText([], { on: { synced: { steps: 'x' } } }), /repos\[0\] has unsupported field on/],
      [manifestText([], { worktree: { template: '${XDG_CONFIG_HOME}/${BRANCH}', main: 'guanghechen' } }),
        /worktree\.remote must be a non-empty string/],
      [manifestText([], { worktree: { remote: REMOTE, template: '${USER}/${BRANCH}', main: 'guanghechen' } }),
        /worktree\.template uses unknown variable \$\{USER\}/],
      [manifestText([], { worktree: { remote: REMOTE, template: '${XDG_CONFIG_HOME}/${BRANCH}', main: 'other' } }),
        /worktree\.main must be one of the branches: other/],
      [manifestText([{ ...branch, links: {} }]), /branches\[1\] has unsupported field links/],
      [manifestText([{ branch: 'a', editions: [] }]), /branches\[1\]\.editions must be a non-empty array/],
      [manifestText([{ branch: 'a', editions: ['linux'] }]), /editions\[0\] must be one of nix, nix-remote, osx, win/],
      [manifestText([{ branch: 'a', editions: ['nix', 'nix'] }]), /editions repeats an edition/],
      [manifestText([branch, branch]), /branches\[2\]\.branch repeats a/],
      [manifestText([{ ...branch, location: '${TMP}/a' }]), /location uses unknown variable/],
      [manifestText([{ ...branch, on: { failed: { steps: 'x' } } }]), /on has unsupported field failed/],
      [manifestText([{ ...branch, on: { synced: { link: {} } } }]), /on\.synced has unsupported field link/],
      [manifestText([{ ...branch, on: { synced: 'make' } }]), /on\.synced must be an object/],
      [manifestText([{ ...branch, on: { synced: {} } }]), /on\.synced\.steps must be a step or a non-empty list/],
      [manifestText([{ ...branch, on: { synced: { steps: [] } } }]), /on\.synced\.steps must be a step or a non-empty list/],
      [manifestText([{ ...branch, on: { synced: { steps: [''] } } }]), /steps\[0\] must be a non-empty string/],
      [manifestText([{ ...branch, on: { synced: { steps: [{ run: 'make' }] } } }]), /steps\[0\]\.cwd must be a non-empty string/],
      [manifestText([{ ...branch, on: { synced: { steps: [{ cwd: '../x', run: 'make' }] } } }]),
        /cwd must stay inside the worktree/],
      [manifestText([{ ...branch, on: { synced: { steps: [{ cwd: path.resolve('/x'), run: 'make' }] } } }]),
        /cwd must stay inside the worktree/],
    ]
    for (const [text, message] of cases) {
      assert.throws(() => parseRepoManifest(text), message, text)
    }
  })

  it('refuses step directories that could leave the worktree in either path style', () => {
    /** @param {string} cwd */
    const withCwd = cwd => manifestText([{ branch: 'a', editions: ['nix'], on: { synced: { steps: [{ cwd, run: 'make' }] } } }])
    for (const cwd of ['C:..\\..\\Windows', 'C:tools', 'c:/tools', '\\tools', '/tools', 'a/../../x', 'a\\..\\b', '..']) {
      assert.throws(() => parseRepoManifest(withCwd(cwd)), /cwd must stay inside the worktree/, cwd)
    }
    for (const cwd of ['tools', 'rust/ghc-tmux-status', 'rust\\ghc-tmux-status', '.', 'a..b']) {
      assert.doesNotThrow(() => parseRepoManifest(withCwd(cwd)), cwd)
    }
  })

  it('accepts only plain branch names, since they become path components', () => {
    for (const name of ['nvim', 'git-delta', 'alacritty-windows', 'team/tools', 'v1.2']) {
      assert.doesNotThrow(() => parseRepoManifest(manifestText([{ branch: name, editions: ['nix'] }])), name)
    }
    for (const name of ['../x', 'a/../b', 'a..b', '-x', '.hidden', 'a/', '/a', 'x.lock', 'x.', 'a b', '']) {
      assert.throws(() => parseRepoManifest(manifestText([{ branch: name, editions: ['nix'] }])), /branch/, name)
    }
  })
})

describe('selectRepoWorktrees', () => {
  const manifest = parseRepoManifest(manifestText([
    { branch: 'karabiner', editions: ['osx'] },
    { branch: 'gemini', editions: ['nix', 'osx'], location: '${HOME}/.gemini' },
    { branch: 'pwsh', editions: ['win'], on: { synced: { steps: 'make' } } },
  ]))

  it('keeps the branches of one edition in manifest order with resolved paths', () => {
    assert.deepEqual(selectRepoWorktrees(manifest, 'osx', VARS), [
      { branch: 'guanghechen', path: path.join(XDG_CONFIG_HOME, 'guanghechen'), on: { changed: [], synced: [] } },
      { branch: 'karabiner', path: path.join(XDG_CONFIG_HOME, 'karabiner'), on: { changed: [], synced: [] } },
      { branch: 'gemini', path: path.join(HOME, '.gemini'), on: { changed: [], synced: [] } },
    ])
    assert.deepEqual(
      selectRepoWorktrees(manifest, 'win', VARS).map(worktree => worktree.branch),
      ['guanghechen', 'pwsh'],
    )
    assert.deepEqual(
      selectRepoWorktrees(manifest, 'nix-remote', VARS).map(worktree => worktree.branch),
      ['guanghechen'],
    )
  })

  it('rejects selected paths that are equal or nested', () => {
    const nested = parseRepoManifest(manifestText([
      { branch: 'outer', editions: ['nix'], location: '${HOME}/config' },
      { branch: 'inner', editions: ['nix'], location: '${HOME}/config/inner' },
    ]))
    assert.throws(() => selectRepoWorktrees(nested, 'nix', VARS), /outer .* and inner .* overlap/)

    const equal = parseRepoManifest(manifestText([
      { branch: 'a', editions: ['nix'], location: '${HOME}/same' },
      { branch: 'b', editions: ['nix'], location: '${HOME}/same' },
    ]))
    assert.throws(() => selectRepoWorktrees(equal, 'nix', VARS), /overlap/)
  })

  it('ignores overlaps between branches of other editions', () => {
    const scoped = parseRepoManifest(manifestText([
      { branch: 'a', editions: ['nix'], location: '${HOME}/same' },
      { branch: 'b', editions: ['osx'], location: '${HOME}/same' },
    ]))
    assert.equal(selectRepoWorktrees(scoped, 'nix', VARS).length, 2)
  })

  it('does not mistake a sibling sharing a prefix for a nested path', () => {
    const siblings = parseRepoManifest(manifestText([
      { branch: 'nvim', editions: ['nix'] },
      { branch: 'nvim-stable', editions: ['nix'] },
    ]))
    assert.equal(selectRepoWorktrees(siblings, 'nix', VARS).length, 3)
  })

  it('rejects a path that does not resolve to an absolute path', () => {
    const relative = parseRepoManifest(manifestText([{ branch: 'a', editions: ['nix'], location: 'config/${BRANCH}' }]))
    assert.throws(() => selectRepoWorktrees(relative, 'nix', VARS), /a resolves to a relative path/)
  })
})
