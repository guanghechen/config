/**
 * Worktree synchronization against the checkout's `origin`. Git runs through argument vectors and
 * hook steps through the platform shell; the rules are documented in doc/arch/repo.md.
 */

/** @import { IRepoEvent, IRepoStep, IRepoWorktree } from '#cli/repo/manifest' */
/** @import { IReporter } from '#stl/reporter' */

import { spawn } from 'node:child_process'
import fs from 'node:fs'
import path from 'node:path'
import { exec } from '#util/command'
import { is_directory } from '#util/path'

/**
 * - `created`: a new worktree, fast-forwarded when its local branch was behind
 * - `updated`: fast-forwarded to `origin`
 * - `synced`: already equal to `origin`
 * - `skipped`: left untouched, with a warning
 * - `failed`: not synced, or a hook step failed
 * @typedef {'created' | 'updated' | 'synced' | 'skipped' | 'failed'} IRepoSyncStatus
 */

/**
 * @typedef {Object} IRepoSyncResult
 * @property {string} branch
 * @property {IRepoSyncStatus} status
 * @property {string} [detail]
 */

/**
 * @typedef {Object} IRepoCheckout
 * @property {string} root - Main worktree whose `origin` every branch tracks
 * @property {string} common - Absolute Git directory shared by all of its worktrees
 */

/** @type {Readonly<Record<IRepoSyncStatus, readonly IRepoEvent[]>>} */
const HOOKS = {
  created: ['changed', 'synced'],
  updated: ['changed', 'synced'],
  synced: ['synced'],
  skipped: [],
  failed: [],
}

/**
 * Remove the repository-local Git variables (`GIT_DIR`, `GIT_WORK_TREE`, ...) that a Git hook
 * passes down; left in place they would aim every later git call and step at that repository.
 *
 * @param {IReporter} reporter
 * @param {NodeJS.ProcessEnv} [env]
 * @returns {Promise<void>}
 */
export async function clearLocalGitEnv(reporter, env = process.env) {
  // Listing the names opens no repository, so stray values cannot break this call.
  const { stdout } = await exec({ reporter, cmd: 'git', args: ['rev-parse', '--local-env-vars'], silent: true })
  for (const name of stdout.split(/\r?\n/)) {
    if (name !== '') delete env[name]
  }
}

/**
 * Bring each worktree up to date with `origin` and run its hooks, one branch at a time. The
 * checkout must be the repository the manifest describes, on its main branch. A branch failure is
 * recorded and later branches still sync; only a mismatched checkout or a failed fetch stops the run.
 *
 * @param {Object} params
 * @param {IReporter} params.reporter
 * @param {string} params.checkout - Main worktree whose `origin` every branch tracks
 * @param {string} params.remote - URL the checkout's `origin` must have, apart from a trailing `.git`
 * @param {string} params.main - Branch the checkout must be on
 * @param {readonly IRepoWorktree[]} params.worktrees
 * @returns {Promise<IRepoSyncResult[]>}
 */
export async function syncRepoWorktrees({ reporter, checkout, remote, main, worktrees }) {
  /** @type {string} */
  let origin
  try {
    origin = await git(reporter, checkout, ['remote', 'get-url', 'origin'])
  } catch (error) {
    throw new Error(`Cannot read the origin of ${checkout}: ${describe(error)}`)
  }
  if (origin.replace(/\.git$/, '') !== remote.replace(/\.git$/, '')) {
    throw new Error(`${checkout} tracks ${redact(origin)}, but the manifest describes ${redact(remote)}`)
  }
  const head = await query(reporter, checkout, ['symbolic-ref', '--quiet', 'HEAD'])
  if (head !== `refs/heads/${main}`) {
    throw new Error(`${checkout} is not on its main branch ${main}`)
  }

  try {
    await git(reporter, checkout, ['fetch', 'origin'])
  } catch (error) {
    throw new Error(`Cannot fetch origin in ${checkout}: ${describe(error)}`)
  }
  // A worktree directory deleted by hand stays registered, and `worktree add` refuses its path.
  await git(reporter, checkout, ['worktree', 'prune'])
  const common = await git(reporter, checkout, ['rev-parse', '--path-format=absolute', '--git-common-dir'])

  /** @type {IRepoSyncResult[]} */
  const results = []
  for (const worktree of worktrees) {
    results.push(await syncWorktree(reporter, { root: checkout, common }, worktree))
  }
  return results
}

/**
 * @param {IReporter} reporter
 * @param {IRepoCheckout} checkout
 * @param {IRepoWorktree} worktree
 * @returns {Promise<IRepoSyncResult>}
 */
async function syncWorktree(reporter, checkout, worktree) {
  /** @type {IRepoSyncResult} */
  let result
  try {
    result = await updateWorktree(reporter, checkout, worktree)
  } catch (error) {
    result = outcome(worktree.branch, 'failed', describe(error))
  }
  report(reporter, result)

  for (const event of HOOKS[result.status]) {
    for (const step of worktree.on[event]) {
      const failure = await runStep(reporter, worktree, event, step)
      if (failure !== undefined) {
        const failed = outcome(worktree.branch, 'failed', failure)
        report(reporter, failed)
        return failed
      }
    }
  }
  return result
}

/**
 * @param {IReporter} reporter
 * @param {IRepoCheckout} checkout
 * @param {IRepoWorktree} worktree
 * @returns {Promise<IRepoSyncResult>}
 */
async function updateWorktree(reporter, checkout, { branch, path: root }) {
  const remote = `refs/remotes/origin/${branch}`
  const hasRemote = await succeeds(reporter, checkout.root, ['rev-parse', '--verify', '--quiet', `${remote}^{commit}`])

  const created = !fs.existsSync(root)
  if (created) {
    if (await succeeds(reporter, checkout.root, ['show-ref', '--verify', '--quiet', `refs/heads/${branch}`])) {
      // With refs/heads/<branch> present, git checks the branch out by name even if a tag shares it.
      await git(reporter, checkout.root, ['worktree', 'add', root, branch])
    } else if (hasRemote) {
      await git(reporter, checkout.root, ['worktree', 'add', '--track', '-b', branch, root, remote])
    } else {
      return outcome(branch, 'failed', `origin has no branch ${branch}`)
    }
  }

  // A path this run did not create is left alone unless it is the expected worktree; a worktree
  // this run created and cannot confirm is a failure instead.
  const mismatch = created ? 'failed' : 'skipped'
  const location = await locate(reporter, root)
  if (!location || !samePath(location.top, root) || !samePath(location.common, checkout.common)) {
    return outcome(branch, mismatch, 'not a worktree of this repository')
  }
  // Compare full refs: `--short` would print `heads/<branch>` when a tag shares the name.
  const head = await query(reporter, root, ['symbolic-ref', '--quiet', 'HEAD'])
  if (head !== `refs/heads/${branch}`) {
    return outcome(branch, mismatch, head ? `on branch ${head.replace(/^refs\/heads\//, '')}` : 'detached HEAD')
  }
  if (!hasRemote) return outcome(branch, 'failed', `origin has no branch ${branch}`)

  const counts = await git(reporter, root, ['rev-list', '--left-right', '--count', `HEAD...${remote}`])
  const [ahead, behind] = counts.split(/\s+/).map(Number)
  if ((await git(reporter, root, ['status', '--porcelain', '--untracked-files=no'])) !== '') {
    return behind > 0
      ? outcome(branch, 'failed', `uncommitted changes; behind ${behind}`)
      : outcome(branch, 'skipped', 'uncommitted changes')
  }
  if (ahead > 0 && behind > 0) return outcome(branch, 'failed', `diverged; ahead ${ahead}, behind ${behind}`)
  if (behind > 0) {
    await git(reporter, root, ['merge', '--ff-only', remote])
    return outcome(branch, created ? 'created' : 'updated', `fast-forwarded ${behind} commit${behind === 1 ? '' : 's'}`)
  }
  if (created) return outcome(branch, 'created', ahead > 0 ? `ahead ${ahead}` : undefined)
  if (ahead > 0) return outcome(branch, 'skipped', `ahead ${ahead}`)
  return outcome(branch, 'synced')
}

/**
 * Run one hook step through the platform shell without stdin; its output goes to the terminal.
 *
 * @param {IReporter} reporter
 * @param {IRepoWorktree} worktree
 * @param {IRepoEvent} event
 * @param {IRepoStep} step
 * @returns {Promise<string | undefined>} why the step failed, or undefined when it succeeded
 */
async function runStep(reporter, { branch, path: root }, event, step) {
  const { cwd, run } = typeof step === 'string' ? { cwd: '.', run: step } : step
  const directory = path.resolve(root, cwd)
  reporter.info(`${branch}: on.${event} › ${run}`)
  if (!is_directory(directory)) return `on.${event} step directory is missing: ${directory}`

  try {
    const exit = await new Promise((resolve, reject) => {
      const child = spawn(run, { cwd: directory, shell: true, stdio: ['ignore', 'inherit', 'inherit'] })
      child.on('error', reject)
      child.on('close', (code, signal) => resolve(code ?? signal))
    })
    return exit === 0 ? undefined : `on.${event} step exited with ${exit}: ${run}`
  } catch (error) {
    return `on.${event} step could not start: ${describe(error)}`
  }
}

/**
 * @param {IReporter} reporter
 * @param {string} cwd
 * @param {readonly string[]} args
 * @returns {Promise<string>}
 */
async function git(reporter, cwd, args) {
  const { stdout } = await exec({ reporter, cmd: 'git', args: ['-C', cwd, ...args], silent: true })
  return stdout
}

/**
 * Run a git query whose non-zero exit means "no".
 *
 * @param {IReporter} reporter
 * @param {string} cwd
 * @param {readonly string[]} args
 * @returns {Promise<string | undefined>} the output, or undefined when git answered "no"
 */
async function query(reporter, cwd, args) {
  try {
    return await git(reporter, cwd, args)
  } catch (error) {
    // `exec` rejects with the numeric exit code; spawn failures such as a missing git carry a string code.
    if (typeof (/** @type {{ code?: unknown }} */ (error)).code === 'number') return undefined
    throw error
  }
}

/**
 * @param {IReporter} reporter
 * @param {string} cwd
 * @param {readonly string[]} args
 * @returns {Promise<boolean>}
 */
async function succeeds(reporter, cwd, args) {
  return (await query(reporter, cwd, args)) !== undefined
}

/**
 * @param {IReporter} reporter
 * @param {string} root
 * @returns {Promise<{ top: string, common: string } | undefined>} undefined outside any repository
 */
async function locate(reporter, root) {
  const output = await query(reporter, root, ['rev-parse', '--path-format=absolute', '--show-toplevel', '--git-common-dir'])
  if (output === undefined) return undefined
  const [top = '', common = ''] = output.split(/\r?\n/)
  return { top, common }
}

/**
 * @param {string} a
 * @param {string} b
 * @returns {boolean}
 */
function samePath(a, b) {
  try {
    return path.relative(fs.realpathSync.native(a), fs.realpathSync.native(b)) === ''
  } catch {
    return false
  }
}

/**
 * @param {string} branch
 * @param {IRepoSyncStatus} status
 * @param {string} [detail]
 * @returns {IRepoSyncResult}
 */
function outcome(branch, status, detail) {
  return detail === undefined ? { branch, status } : { branch, status, detail }
}

/**
 * @param {IReporter} reporter
 * @param {IRepoSyncResult} result
 */
function report(reporter, { branch, status, detail }) {
  const message = detail === undefined ? `${branch}: ${status}` : `${branch}: ${status} (${detail})`
  if (status === 'failed') reporter.error(message)
  else if (status === 'skipped') reporter.warn(message)
  else reporter.info(message)
}

/**
 * Hide the user information of a `scheme://` URL, which may carry a token.
 *
 * @param {string} url
 * @returns {string}
 */
function redact(url) {
  return url.replace(/^([a-z][a-z0-9+.-]*:\/\/)[^/@]*@/i, '$1***@')
}

/**
 * The most useful line of a failed command: git's `fatal:` / `error:` line when there is one.
 *
 * @param {unknown} error
 * @returns {string}
 */
function describe(error) {
  const { stderr, message } = /** @type {{ stderr?: unknown, message?: unknown }} */ (error ?? {})
  const lines = typeof stderr === 'string' ? stderr.split(/\r?\n/).filter(line => line.trim() !== '') : []
  return lines.find(line => /^(fatal|error):/.test(line)) ?? lines.at(-1) ?? (typeof message === 'string' ? message : String(error))
}
