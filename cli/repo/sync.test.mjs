import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { after, describe, it } from 'node:test'
import { clearLocalGitEnv, syncRepoWorktrees } from '#cli/repo/sync'
import { Reporter } from '#stl/reporter'

/** @import { IRepoHooks, IRepoWorktree } from '#cli/repo/manifest' */

const sandbox = fs.mkdtempSync(path.join(os.tmpdir(), 'repo-sync-'))
const gitConfig = path.join(sandbox, 'gitconfig')
fs.writeFileSync(gitConfig, '')
// Keep the developer's Git configuration (signing, hooks, default branch) out of these repositories.
Object.assign(process.env, {
  GIT_CONFIG_GLOBAL: gitConfig,
  GIT_CONFIG_NOSYSTEM: '1',
  GIT_AUTHOR_NAME: 'test',
  GIT_AUTHOR_EMAIL: 'test@example.com',
  GIT_COMMITTER_NAME: 'test',
  GIT_COMMITTER_EMAIL: 'test@example.com',
})
after(() => fs.rmSync(sandbox, { recursive: true, force: true }))

const reporter = new Reporter({ output: () => {} })
const LOG_HOOKS = { changed: ['echo changed>>hooks.log'], synced: ['echo synced>>hooks.log'] }

/**
 * @param {string} cwd
 * @param {...string} args
 * @returns {string}
 */
function git(cwd, ...args) {
  const result = spawnSync('git', ['-C', cwd, ...args], { encoding: 'utf8' })
  assert.equal(result.status, 0, `git ${args.join(' ')}: ${result.stderr}`)
  return result.stdout.trim()
}

/**
 * @param {string} repo
 * @param {string} file
 * @param {string} content
 */
function commit(repo, file, content) {
  fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true })
  fs.writeFileSync(path.join(repo, file), content)
  git(repo, 'add', file)
  git(repo, 'commit', '-m', `update ${file}`)
}

/**
 * A bare origin holding `main` plus the given branches, a seed clone that publishes new commits,
 * and the checkout on `main` whose worktrees the tests sync.
 *
 * @param {readonly string[]} branches
 */
function fixture(branches) {
  const root = fs.mkdtempSync(path.join(sandbox, 'case-'))
  const origin = path.join(root, 'origin.git')
  const seed = path.join(root, 'seed')
  const checkout = path.join(root, 'config', 'main')
  git(root, 'init', '--bare', '--initial-branch=main', origin)
  git(root, 'init', '--initial-branch=main', seed)
  git(seed, 'remote', 'add', 'origin', origin)
  commit(seed, 'README.md', 'main\n')
  git(seed, 'push', 'origin', 'main')
  for (const branch of branches) {
    git(seed, 'switch', '-c', branch, 'main')
    commit(seed, 'file.txt', `${branch}\n`)
    git(seed, 'push', 'origin', branch)
  }
  git(root, 'clone', '--branch', 'main', origin, checkout)

  /**
   * @param {string} branch
   * @param {Partial<IRepoHooks>} [on]
   * @returns {IRepoWorktree}
   */
  const worktree = (branch, on = {}) => ({
    branch,
    path: path.join(root, 'config', branch),
    on: { changed: [], synced: [], ...on },
  })
  /**
   * @param {readonly IRepoWorktree[]} worktrees
   * @param {{ remote?: string, main?: string }} [manifest]
   */
  const sync = (worktrees, manifest = {}) =>
    syncRepoWorktrees({ reporter, checkout, remote: origin, main: 'main', worktrees, ...manifest })
  /**
   * @param {string} branch
   * @param {string} [file]
   */
  const publish = (branch, file = 'file.txt') => {
    git(seed, 'switch', branch)
    commit(seed, file, `${branch} ${Math.random()}\n`)
    git(seed, 'push', 'origin', branch)
  }
  return { root, origin, checkout, worktree, sync, publish }
}

/**
 * @param {string} directory
 * @returns {string[]}
 */
function hookLog(directory) {
  const file = path.join(directory, 'hooks.log')
  if (!fs.existsSync(file)) return []
  return fs.readFileSync(file, 'utf8').split(/\r?\n/).map(line => line.trim()).filter(Boolean)
}

describe('syncRepoWorktrees', () => {
  it('creates missing worktrees that track origin and runs on.changed, then on.synced', async () => {
    const { checkout, worktree, sync } = fixture(['alpha'])
    const alpha = worktree('alpha', LOG_HOOKS)
    const main = { ...worktree('main', { synced: LOG_HOOKS.synced }), path: checkout }

    assert.deepEqual(await sync([main, alpha]), [
      { branch: 'main', status: 'synced' },
      { branch: 'alpha', status: 'created' },
    ])
    assert.equal(git(alpha.path, 'rev-parse', '--abbrev-ref', '@{upstream}'), 'origin/alpha')
    assert.deepEqual(hookLog(alpha.path), ['changed', 'synced'])
    assert.deepEqual(hookLog(checkout), ['synced'])
  })

  it('fast-forwards a worktree that is behind and runs only on.synced for a current one', async () => {
    const { worktree, sync, publish } = fixture(['alpha', 'beta'])
    const alpha = worktree('alpha', LOG_HOOKS)
    const beta = worktree('beta', LOG_HOOKS)
    await sync([alpha, beta])
    for (const { path: directory } of [alpha, beta]) fs.rmSync(path.join(directory, 'hooks.log'))

    publish('alpha')
    assert.deepEqual(await sync([alpha, beta]), [
      { branch: 'alpha', status: 'updated', detail: 'fast-forwarded 1 commit' },
      { branch: 'beta', status: 'synced' },
    ])
    assert.deepEqual(hookLog(alpha.path), ['changed', 'synced'])
    assert.deepEqual(hookLog(beta.path), ['synced'])
  })

  it('leaves tracked changes alone and fails only when they block an update', async () => {
    const { worktree, sync, publish } = fixture(['alpha'])
    const alpha = worktree('alpha', { synced: LOG_HOOKS.synced })
    await sync([alpha])
    fs.rmSync(path.join(alpha.path, 'hooks.log'))
    fs.writeFileSync(path.join(alpha.path, 'file.txt'), 'local edit\n')

    assert.deepEqual(await sync([alpha]), [{ branch: 'alpha', status: 'skipped', detail: 'uncommitted changes' }])
    publish('alpha')
    assert.deepEqual(await sync([alpha]), [
      { branch: 'alpha', status: 'failed', detail: 'uncommitted changes; behind 1' },
    ])
    assert.equal(fs.readFileSync(path.join(alpha.path, 'file.txt'), 'utf8'), 'local edit\n')
    assert.deepEqual(hookLog(alpha.path), [])
  })

  it('skips paths that are not worktrees of the checkout on the expected branch', async () => {
    const { root, worktree, sync } = fixture(['alpha', 'beta', 'gamma'])
    const alpha = worktree('alpha')
    const beta = worktree('beta')
    const gamma = worktree('gamma')
    fs.mkdirSync(alpha.path, { recursive: true })
    fs.writeFileSync(path.join(alpha.path, 'keep.txt'), 'keep\n')
    git(root, 'init', '--initial-branch=beta', beta.path)
    await sync([gamma])
    git(gamma.path, 'switch', '-c', 'other')

    assert.deepEqual(await sync([alpha, beta, gamma]), [
      { branch: 'alpha', status: 'skipped', detail: 'not a worktree of this repository' },
      { branch: 'beta', status: 'skipped', detail: 'not a worktree of this repository' },
      { branch: 'gamma', status: 'skipped', detail: 'on branch other' },
    ])
    assert.deepEqual(fs.readdirSync(alpha.path), ['keep.txt'])
  })

  it('warns about local commits and fails once the branch diverges', async () => {
    const { worktree, sync, publish } = fixture(['alpha'])
    const alpha = worktree('alpha', LOG_HOOKS)
    await sync([alpha])
    fs.rmSync(path.join(alpha.path, 'hooks.log'))
    commit(alpha.path, 'local.txt', 'local\n')

    assert.deepEqual(await sync([alpha]), [{ branch: 'alpha', status: 'skipped', detail: 'ahead 1' }])
    publish('alpha')
    assert.deepEqual(await sync([alpha]), [
      { branch: 'alpha', status: 'failed', detail: 'diverged; ahead 1, behind 1' },
    ])
    assert.deepEqual(hookLog(alpha.path), [])
  })

  it('checks out an existing local branch by name even when a tag shares it', async () => {
    const { checkout, worktree, sync } = fixture(['alpha'])
    git(checkout, 'branch', 'alpha', 'origin/alpha')
    git(checkout, 'tag', 'alpha', 'main')
    const alpha = worktree('alpha')

    assert.deepEqual(await sync([alpha]), [{ branch: 'alpha', status: 'created' }])
    assert.equal(git(alpha.path, 'symbolic-ref', 'HEAD'), 'refs/heads/alpha')
    assert.equal(fs.readFileSync(path.join(alpha.path, 'file.txt'), 'utf8'), 'alpha\n')
  })

  it('fails a branch at its first failing step and still syncs later branches', async () => {
    const { worktree, sync } = fixture(['alpha', 'beta'])
    const alpha = worktree('alpha', { changed: ['exit 3', 'echo after>>hooks.log'], synced: LOG_HOOKS.synced })
    const beta = worktree('beta')

    assert.deepEqual(await sync([alpha, beta]), [
      { branch: 'alpha', status: 'failed', detail: 'on.changed step exited with 3: exit 3' },
      { branch: 'beta', status: 'created' },
    ])
    assert.deepEqual(hookLog(alpha.path), [])
  })

  it('runs a step in the directory it names inside the worktree', async () => {
    const { worktree, sync, publish } = fixture(['alpha', 'beta'])
    publish('alpha', 'tools/keep.txt')
    const alpha = worktree('alpha', { synced: [{ cwd: 'tools', run: 'echo here>>hooks.log' }] })
    const beta = worktree('beta', { synced: [{ cwd: 'missing', run: 'echo here>>hooks.log' }] })

    const [alphaResult, betaResult] = await sync([alpha, beta])
    assert.deepEqual(alphaResult, { branch: 'alpha', status: 'created' })
    assert.deepEqual(hookLog(path.join(alpha.path, 'tools')), ['here'])
    assert.equal(betaResult.status, 'failed')
    assert.match(betaResult.detail ?? '', /^on\.synced step directory is missing: .*missing$/)
  })

  it('recreates a worktree whose directory was deleted without pruning', async () => {
    const { worktree, sync } = fixture(['alpha'])
    const alpha = worktree('alpha')
    await sync([alpha])
    fs.rmSync(alpha.path, { recursive: true, force: true })

    assert.deepEqual(await sync([alpha]), [{ branch: 'alpha', status: 'created' }])
  })

  it('keeps the registrations of other worktrees whose directories are away', async () => {
    const { worktree, sync } = fixture(['alpha', 'beta'])
    const alpha = worktree('alpha')
    const beta = worktree('beta')
    await sync([alpha, beta])
    const parked = `${beta.path}-parked`
    fs.renameSync(beta.path, parked)
    fs.rmSync(alpha.path, { recursive: true, force: true })

    assert.deepEqual(await sync([alpha]), [{ branch: 'alpha', status: 'created' }])
    fs.renameSync(parked, beta.path)
    assert.equal(git(beta.path, 'symbolic-ref', 'HEAD'), 'refs/heads/beta')
  })

  it('fails a missing worktree whose registration is locked', async () => {
    const { checkout, worktree, sync } = fixture(['alpha'])
    const alpha = worktree('alpha')
    await sync([alpha])
    git(checkout, 'worktree', 'lock', alpha.path)
    fs.rmSync(alpha.path, { recursive: true, force: true })

    const [result] = await sync([alpha])
    assert.equal(result.status, 'failed')
    assert.match(result.detail ?? '', /locked/)
    assert.equal(fs.existsSync(alpha.path), false)
  })

  it('fails a branch that origin does not have', async () => {
    const { worktree, sync } = fixture([])
    const ghost = worktree('ghost')

    assert.deepEqual(await sync([ghost]), [{ branch: 'ghost', status: 'failed', detail: 'origin has no branch ghost' }])
    assert.equal(fs.existsSync(ghost.path), false)
  })

  it('stops before touching any worktree when origin cannot be fetched', async () => {
    const { root, checkout, worktree, sync } = fixture(['alpha'])
    const missing = path.join(root, 'missing.git')
    git(checkout, 'remote', 'set-url', 'origin', missing)
    const alpha = worktree('alpha')

    await assert.rejects(sync([alpha], { remote: missing }), /^Error: Cannot fetch origin in /)
    assert.equal(fs.existsSync(alpha.path), false)
  })

  it('refuses a checkout whose origin is not the manifest remote, hiding credentials', async () => {
    const { worktree, sync } = fixture(['alpha'])
    const alpha = worktree('alpha')

    await assert.rejects(
      sync([alpha], { remote: 'https://user:p@ss@example.invalid/other.git' }),
      error => {
        const { message } = /** @type {Error} */ (error)
        assert.match(message, /tracks .* but the manifest describes https:\/\/\*\*\*@example\.invalid\/other\.git$/)
        assert.doesNotMatch(message, /p@ss|ss@/)
        return true
      },
    )
    assert.equal(fs.existsSync(alpha.path), false)
  })

  it('treats the manifest remote with or without a trailing .git as the same origin', async () => {
    const { origin, worktree, sync } = fixture(['alpha'])

    assert.deepEqual(await sync([worktree('alpha')], { remote: origin.replace(/\.git$/, '') }), [
      { branch: 'alpha', status: 'created' },
    ])
  })

  it('refuses a checkout that is not on its main branch', async () => {
    const { checkout, worktree, sync } = fixture(['alpha'])
    git(checkout, 'switch', '-c', 'elsewhere')
    const alpha = worktree('alpha')

    await assert.rejects(sync([alpha]), /is not on its main branch main$/)
    assert.equal(fs.existsSync(alpha.path), false)
  })

  it('hides the user information of each URL up to the end of its authority', async () => {
    const { worktree, sync } = fixture(['alpha'])
    /** @type {Array<[string, string]>} */
    const cases = [
      ['https://tok@example.invalid?q=a@b', 'https://***@example.invalid?q=a@b'],
      ['https://tok@example.invalid#f@x', 'https://***@example.invalid#f@x'],
      ['https://example.invalid/u@v.git', 'https://example.invalid/u@v.git'],
      ['1https://tok@example.invalid/x', '1https://***@example.invalid/x'],
      ['.https://tok@example.invalid/x', '.https://***@example.invalid/x'],
    ]
    for (const [remote, shown] of cases) {
      await assert.rejects(sync([worktree('alpha')], { remote }), error => {
        const { message } = /** @type {Error} */ (error)
        assert.ok(message.endsWith(`the manifest describes ${shown}`), message)
        assert.doesNotMatch(message, /tok/)
        return true
      })
    }
  })

  it('scans for credentials in linear time, even on a very long line', async () => {
    const { worktree, sync } = fixture(['alpha'])
    // A long run that never completes a URL with user information is what a backtracking scan
    // retries from every position.
    const remote = `https://${'x'.repeat(150_000)}.git`
    const started = performance.now()

    await assert.rejects(sync([worktree('alpha')], { remote }), error => {
      assert.ok(/** @type {Error} */ (error).message.endsWith(`describes ${remote}`))
      return true
    })
    assert.ok(performance.now() - started < 2000, `took ${performance.now() - started} ms`)
  })

  it('starts git in the checkout, never in a directory it has not identified', { skip: process.platform === 'win32' }, async () => {
    const { root, worktree, sync } = fixture(['alpha'])
    const alpha = worktree('alpha')
    const marker = path.join(root, 'planted-git-ran')
    fs.mkdirSync(alpha.path, { recursive: true })
    fs.writeFileSync(path.join(alpha.path, 'git'), `#!/bin/sh\ntouch ${JSON.stringify(marker)}\nexit 1\n`, { mode: 0o755 })
    // A relative PATH entry makes POSIX look for `git` in the start directory, as Windows always does.
    const searchPath = process.env.PATH
    process.env.PATH = `.${path.delimiter}${searchPath}`
    try {
      assert.deepEqual(await sync([alpha]), [
        { branch: 'alpha', status: 'skipped', detail: 'not a worktree of this repository' },
      ])
    } finally {
      process.env.PATH = searchPath
    }
    assert.equal(fs.existsSync(marker), false)
  })

  it('recognizes a registration after several directories above the worktree are gone', { skip: process.platform === 'win32' }, async () => {
    const { root, worktree, sync } = fixture(['alpha'])
    const link = path.join(root, 'link')
    fs.symlinkSync(path.join(root, 'config'), link)
    const alpha = { ...worktree('alpha'), path: path.join(link, 'deep', 'alpha') }
    assert.deepEqual(await sync([alpha]), [{ branch: 'alpha', status: 'created' }])
    fs.rmSync(path.join(link, 'deep'), { recursive: true, force: true })

    assert.deepEqual(await sync([alpha]), [{ branch: 'alpha', status: 'created' }])
  })

  it('compares the configured origin, not one rewritten by insteadOf', { skip: process.platform === 'win32' }, async () => {
    const { origin, checkout, worktree, sync } = fixture(['alpha'])
    git(checkout, 'config', `url.file://${origin}.insteadOf`, origin)
    assert.equal(git(checkout, 'remote', 'get-url', 'origin'), `file://${origin}`)

    assert.deepEqual(await sync([worktree('alpha')]), [{ branch: 'alpha', status: 'created' }])
  })

  it('fails a worktree whose branch origin has deleted', async () => {
    const { root, worktree, sync } = fixture(['alpha'])
    const alpha = worktree('alpha')
    await sync([alpha])
    git(path.join(root, 'seed'), 'push', 'origin', '--delete', 'alpha')

    assert.deepEqual(await sync([alpha]), [{ branch: 'alpha', status: 'failed', detail: 'origin has no branch alpha' }])
  })

  it('refuses a step directory that a symlink leads outside the worktree', { skip: process.platform === 'win32' }, async () => {
    const { root, worktree, sync } = fixture(['alpha'])
    await sync([worktree('alpha')])
    const outside = path.join(root, 'outside')
    fs.mkdirSync(outside)
    const alpha = worktree('alpha', { synced: [{ cwd: 'escape', run: 'echo here>>hooks.log' }] })
    fs.symlinkSync(outside, path.join(alpha.path, 'escape'))

    const [result] = await sync([alpha])
    assert.equal(result.status, 'failed')
    assert.match(result.detail ?? '', /^on\.synced step directory leads outside the worktree: /)
    assert.deepEqual(hookLog(outside), [])
  })

  it('replaces control characters in what it reports', async () => {
    /** @type {string[]} */
    const lines = []
    const recording = new Reporter({ output: (_level, _parts, args) => lines.push(args.map(String).join(' ')) })
    const { origin, checkout, worktree } = fixture(['alpha'])
    const alpha = worktree('alpha', { synced: ['exit 3 # \u001b]0;title\u0007'] })

    const [result] = await syncRepoWorktrees({ reporter: recording, checkout, remote: origin, main: 'main', worktrees: [alpha] })
    assert.equal(result.status, 'failed')
    assert.ok(lines.length > 0)
    assert.ok(lines.every(line => !/\p{Cc}/u.test(line)), JSON.stringify(lines))
    assert.ok(lines.some(line => line.includes('\uFFFD]0;title\uFFFD')), JSON.stringify(lines))
  })
})

describe('clearLocalGitEnv', () => {
  it('removes repository-local Git variables and keeps the rest', async () => {
    /** @type {NodeJS.ProcessEnv} */
    const env = {
      GIT_DIR: '/elsewhere/.git',
      GIT_WORK_TREE: '/elsewhere',
      GIT_INDEX_FILE: '/elsewhere/index',
      GIT_AUTHOR_NAME: 'kept',
      HOME: '/home/user',
    }
    await clearLocalGitEnv(reporter, sandbox, env)

    assert.deepEqual(env, { GIT_AUTHOR_NAME: 'kept', HOME: '/home/user' })
  })

  it('lets a run started from another repository sync this checkout', async () => {
    const { root, worktree, sync } = fixture(['alpha'])
    const alpha = worktree('alpha')
    process.env.GIT_DIR = path.join(root, 'seed', '.git')
    process.env.GIT_WORK_TREE = path.join(root, 'seed')
    try {
      await clearLocalGitEnv(reporter, root)
      assert.deepEqual(await sync([alpha]), [{ branch: 'alpha', status: 'created' }])
    } finally {
      delete process.env.GIT_DIR
      delete process.env.GIT_WORK_TREE
    }
  })
})
