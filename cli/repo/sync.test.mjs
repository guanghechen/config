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
      sync([alpha], { remote: 'https://user:secret@example.invalid/other.git' }),
      error => {
        const { message } = /** @type {Error} */ (error)
        assert.match(message, /tracks .* but the manifest describes https:\/\/\*\*\*@example\.invalid\/other\.git$/)
        assert.doesNotMatch(message, /secret/)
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
    await clearLocalGitEnv(reporter, env)

    assert.deepEqual(env, { GIT_AUTHOR_NAME: 'kept', HOME: '/home/user' })
  })

  it('lets a run started from another repository sync this checkout', async () => {
    const { root, worktree, sync } = fixture(['alpha'])
    const alpha = worktree('alpha')
    process.env.GIT_DIR = path.join(root, 'seed', '.git')
    process.env.GIT_WORK_TREE = path.join(root, 'seed')
    try {
      await clearLocalGitEnv(reporter)
      assert.deepEqual(await sync([alpha]), [{ branch: 'alpha', status: 'created' }])
    } finally {
      delete process.env.GIT_DIR
      delete process.env.GIT_WORK_TREE
    }
  })
})
