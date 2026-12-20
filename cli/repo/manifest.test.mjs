import assert from 'node:assert/strict'
import path from 'node:path'
import { describe, it } from 'node:test'
import { parseRepoManifest, selectRepoWorktrees } from '#cli/repo/manifest'

const HOME = path.resolve('/home/user')
const XDG_CONFIG_HOME = path.join(HOME, '.config')
const VARS = { HOME, XDG_CONFIG_HOME }

/**
 * @param {Record<string, unknown>[]} branches
 * @param {string} [template]
 * @returns {string}
 */
function manifestText(branches, template = '${XDG_CONFIG_HOME}/${BRANCH}') {
  return JSON.stringify({ template, branches })
}

describe('parseRepoManifest', () => {
  it('reads branches, locations, and hooks, defaulting missing hooks to none', () => {
    const manifest = parseRepoManifest(manifestText([
      { branch: 'bat', editions: ['nix', 'osx'] },
      { branch: 'gemini', editions: ['osx'], location: '${HOME}/.gemini' },
      {
        branch: 'tmux',
        editions: ['nix'],
        on: { changed: [{ cwd: 'rust/status', run: 'cargo build' }], synced: ['make'] },
      },
    ]))

    assert.equal(manifest.template, '${XDG_CONFIG_HOME}/${BRANCH}')
    assert.deepEqual(manifest.branches, [
      { branch: 'bat', editions: ['nix', 'osx'], location: undefined, on: { changed: [], synced: [] } },
      { branch: 'gemini', editions: ['osx'], location: '${HOME}/.gemini', on: { changed: [], synced: [] } },
      {
        branch: 'tmux',
        editions: ['nix'],
        location: undefined,
        on: { changed: [{ cwd: 'rust/status', run: 'cargo build' }], synced: ['make'] },
      },
    ])
  })

  it('rejects malformed manifests before any branch is used', () => {
    /** @type {Array<[string, RegExp]>} */
    const cases = [
      ['{', /manifest is not JSON/],
      [JSON.stringify({ template: 'x', branches: [], extra: 1 }), /manifest has unknown field extra/],
      [JSON.stringify({ branches: [] }), /template must be a non-empty string/],
      [JSON.stringify({ template: '${XDG_CONFIG_HOME}/${BRANCH}' }), /branches must be an array/],
      [manifestText([], '${USER}/${BRANCH}'), /template uses unknown variable \$\{USER\}/],
      [manifestText([{ branch: 'a', editions: ['nix'], links: {} }]), /branches\[0\] has unknown field links/],
      [manifestText([{ branch: 'a', editions: [] }]), /branches\[0\]\.editions must be a non-empty array/],
      [manifestText([{ branch: 'a', editions: ['linux'] }]), /editions\[0\] must be one of nix, nix-remote, osx, win/],
      [manifestText([{ branch: 'a', editions: ['nix', 'nix'] }]), /editions repeats an edition/],
      [
        manifestText([{ branch: 'a', editions: ['nix'] }, { branch: 'a', editions: ['osx'] }]),
        /branches\[1\]\.branch repeats a/,
      ],
      [manifestText([{ branch: 'a', editions: ['nix'], location: '${TMP}/a' }]), /location uses unknown variable/],
      [manifestText([{ branch: 'a', editions: ['nix'], on: { failed: ['x'] } }]), /on has unknown field failed/],
      [manifestText([{ branch: 'a', editions: ['nix'], on: { synced: 'make' } }]), /on\.synced must be a non-empty array/],
      [manifestText([{ branch: 'a', editions: ['nix'], on: { synced: [] } }]), /on\.synced must be a non-empty array/],
      [manifestText([{ branch: 'a', editions: ['nix'], on: { synced: [''] } }]), /synced\[0\] must be a non-empty string/],
      [
        manifestText([{ branch: 'a', editions: ['nix'], on: { synced: [{ run: 'make' }] } }]),
        /synced\[0\]\.cwd must be a non-empty string/,
      ],
      [
        manifestText([{ branch: 'a', editions: ['nix'], on: { synced: [{ cwd: '../x', run: 'make' }] } }]),
        /cwd must stay inside the worktree/,
      ],
      [
        manifestText([{ branch: 'a', editions: ['nix'], on: { synced: [{ cwd: path.resolve('/x'), run: 'make' }] } }]),
        /cwd must stay inside the worktree/,
      ],
    ]
    for (const [text, message] of cases) {
      assert.throws(() => parseRepoManifest(text), message, text)
    }
  })

  it('accepts only plain branch names, since they become path components', () => {
    for (const branch of ['nvim', 'git-delta', 'alacritty-windows', 'team/tools', 'v1.2']) {
      assert.doesNotThrow(() => parseRepoManifest(manifestText([{ branch, editions: ['nix'] }])), branch)
    }
    for (const branch of ['../x', 'a/../b', 'a..b', '-x', '.hidden', 'a/', '/a', 'x.lock', 'x.', 'a b', '']) {
      assert.throws(() => parseRepoManifest(manifestText([{ branch, editions: ['nix'] }])), /branch/, branch)
    }
  })
})

describe('selectRepoWorktrees', () => {
  const manifest = parseRepoManifest(manifestText([
    { branch: 'guanghechen', editions: ['nix', 'osx', 'win'] },
    { branch: 'karabiner', editions: ['osx'] },
    { branch: 'gemini', editions: ['nix', 'osx'], location: '${HOME}/.gemini' },
    { branch: 'pwsh', editions: ['win'], on: { synced: ['make'] } },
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
    assert.deepEqual(selectRepoWorktrees(manifest, 'nix-remote', VARS), [])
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
    assert.equal(selectRepoWorktrees(scoped, 'nix', VARS).length, 1)
  })

  it('does not mistake a sibling sharing a prefix for a nested path', () => {
    const siblings = parseRepoManifest(manifestText([
      { branch: 'nvim', editions: ['nix'] },
      { branch: 'nvim-stable', editions: ['nix'] },
    ]))
    assert.equal(selectRepoWorktrees(siblings, 'nix', VARS).length, 2)
  })

  it('rejects a path that does not resolve to an absolute path', () => {
    const relative = parseRepoManifest(manifestText([{ branch: 'a', editions: ['nix'], location: 'config/${BRANCH}' }]))
    assert.throws(() => selectRepoWorktrees(relative, 'nix', VARS), /a resolves to a relative path/)
  })
})
