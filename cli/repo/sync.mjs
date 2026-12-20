/**
 * Worktree synchronization against the checkout's `origin`. Every git process starts in the
 * checkout and names its target with `-C`; hook steps run through the platform shell. The rules
 * are documented in doc/arch/repo.md.
 */

/** @import { IRepoEvent, IRepoStep, IRepoWorktree } from '#cli/repo/manifest' */
/** @import { IReporter } from '#stl/reporter' */

import { spawn } from 'node:child_process'
import fs from 'node:fs'
import path from 'node:path'
import { exec } from '#util/command'
import { is_directory, is_within } from '#util/path'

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
 * Git commands that all start in one trusted directory and name their target with `-C`: Windows
 * resolves a bare `git` in the start directory before `PATH`, and a target not yet confirmed as a
 * worktree of this repository may contain anything.
 *
 * @typedef {Object} IRepoGit
 * @property {(target: string, args: readonly string[]) => Promise<string>} run
 * @property {(target: string, args: readonly string[]) => Promise<string | undefined>} query - The
 *   output, or undefined when git answers "no" with a non-zero exit
 */

/**
 * @typedef {Object} IRepoCheckout
 * @property {string} root - Main worktree whose `origin` every branch tracks
 * @property {string} common - Absolute Git directory shared by all of its worktrees
 * @property {IRepoGit} git - Git commands started in `root`
 */

/** Longest command message a report quotes; a remote can make git print a line of any length. */
const MAX_DETAIL = 4096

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
 * @param {string} start - Trusted directory to start git in
 * @param {NodeJS.ProcessEnv} [env]
 * @returns {Promise<void>}
 */
export async function clearLocalGitEnv(reporter, start, env = process.env) {
  // Listing the names opens no repository, so stray values cannot break this call.
  const { stdout } = await exec({ reporter, cmd: 'git', args: ['rev-parse', '--local-env-vars'], cwd: start, silent: true })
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
  const git = gitFrom(reporter, checkout)
  /** @type {string} */
  let origin
  try {
    // The configured URL: `git remote get-url` would apply url.<base>.insteadOf rewrites.
    origin = await git.run(checkout, ['config', '--get', 'remote.origin.url'])
  } catch (error) {
    throw new Error(`Cannot read the origin of ${checkout}: ${describe(error)}`)
  }
  if (origin.replace(/\.git$/, '') !== remote.replace(/\.git$/, '')) {
    throw new Error(printable(redact(`${checkout} tracks ${origin}, but the manifest describes ${remote}`)))
  }
  const head = await git.query(checkout, ['symbolic-ref', '--quiet', 'HEAD'])
  if (head !== `refs/heads/${main}`) {
    throw new Error(`${checkout} is not on its main branch ${main}`)
  }

  try {
    // Pruning drops remote-tracking branches that origin deleted, so they stop reading as synced.
    await git.run(checkout, ['fetch', '--prune', 'origin'])
  } catch (error) {
    throw new Error(`Cannot fetch origin in ${checkout}: ${describe(error)}`)
  }
  const common = await git.run(checkout, ['rev-parse', '--path-format=absolute', '--git-common-dir'])

  /** @type {IRepoSyncResult[]} */
  const results = []
  for (const worktree of worktrees) {
    results.push(await syncWorktree(reporter, { root: checkout, common, git }, worktree))
  }
  return results
}

/**
 * @param {IReporter} reporter
 * @param {string} start
 * @returns {IRepoGit}
 */
function gitFrom(reporter, start) {
  /** @type {IRepoGit['run']} */
  const run = async (target, args) =>
    (await exec({ reporter, cmd: 'git', args: ['-C', target, ...args], cwd: start, silent: true })).stdout
  return {
    run,
    async query(target, args) {
      try {
        return await run(target, args)
      } catch (error) {
        // `exec` rejects with the numeric exit code; spawn failures such as a missing git carry a string code.
        if (typeof (/** @type {{ code?: unknown }} */ (error)).code === 'number') return undefined
        throw error
      }
    },
  }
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
    result = await updateWorktree(checkout, worktree)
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
 * @param {IRepoCheckout} checkout
 * @param {IRepoWorktree} worktree
 * @returns {Promise<IRepoSyncResult>}
 */
async function updateWorktree(checkout, { branch, path: root }) {
  const { git } = checkout
  const remote = `refs/remotes/origin/${branch}`
  const hasRemote = (await git.query(checkout.root, ['rev-parse', '--verify', '--quiet', `${remote}^{commit}`])) !== undefined

  const created = !fs.existsSync(root)
  if (created) {
    // A worktree directory deleted by hand stays registered, and `worktree add` refuses its path.
    // Unregister that one path only: `git worktree prune` would also drop worktrees whose
    // directories are merely unavailable for now, such as on an unmounted disk.
    const registered = await registration(checkout, root)
    if (registered !== undefined) {
      // `worktree remove` deletes a directory that is back, ignored files included, so look again.
      if (fs.existsSync(root)) return outcome(branch, 'skipped', 'path appeared during the sync')
      await git.run(checkout.root, ['worktree', 'remove', registered])
    }
    if ((await git.query(checkout.root, ['show-ref', '--verify', '--quiet', `refs/heads/${branch}`])) !== undefined) {
      // With refs/heads/<branch> present, git checks the branch out by name even if a tag shares it.
      await git.run(checkout.root, ['worktree', 'add', root, branch])
    } else if (hasRemote) {
      await git.run(checkout.root, ['worktree', 'add', '--track', '-b', branch, root, remote])
    } else {
      return outcome(branch, 'failed', `origin has no branch ${branch}`)
    }
  }

  // A path this run did not create is left alone unless it is the expected worktree; a worktree
  // this run created and cannot confirm is a failure instead.
  const mismatch = created ? 'failed' : 'skipped'
  const location = await locate(git, root)
  if (!location || !samePath(location.top, root) || !samePath(location.common, checkout.common)) {
    return outcome(branch, mismatch, 'not a worktree of this repository')
  }
  // Compare full refs: `--short` would print `heads/<branch>` when a tag shares the name.
  const head = await git.query(root, ['symbolic-ref', '--quiet', 'HEAD'])
  if (head !== `refs/heads/${branch}`) {
    return outcome(branch, mismatch, head ? `on branch ${head.replace(/^refs\/heads\//, '')}` : 'detached HEAD')
  }
  if (!hasRemote) return outcome(branch, 'failed', `origin has no branch ${branch}`)

  const counts = await git.run(root, ['rev-list', '--left-right', '--count', `HEAD...${remote}`])
  const [ahead, behind] = counts.split(/\s+/).map(Number)
  if ((await git.run(root, ['status', '--porcelain', '--untracked-files=no'])) !== '') {
    return behind > 0
      ? outcome(branch, 'failed', `uncommitted changes; behind ${behind}`)
      : outcome(branch, 'skipped', 'uncommitted changes')
  }
  if (ahead > 0 && behind > 0) return outcome(branch, 'failed', `diverged; ahead ${ahead}, behind ${behind}`)
  if (behind > 0) {
    await git.run(root, ['merge', '--ff-only', remote])
    return outcome(branch, created ? 'created' : 'updated', `fast-forwarded ${behind} commit${behind === 1 ? '' : 's'}`)
  }
  if (created) return outcome(branch, 'created', ahead > 0 ? `ahead ${ahead}` : undefined)
  if (ahead > 0) return outcome(branch, 'skipped', `ahead ${ahead}`)
  return outcome(branch, 'synced')
}

/**
 * Run one hook step through the platform shell without stdin; its output goes to the terminal.
 * Never throws: every problem fails the step, so later branches still sync.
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
  reporter.info(printable(`${branch}: on.${event} › ${run}`))
  /** @type {boolean} */
  let inside
  try {
    if (!is_directory(directory)) return `on.${event} step directory is missing: ${directory}`
    // The manifest only allows relative names, but a symlink inside the worktree may point anywhere.
    inside = is_within(fs.realpathSync.native(root), fs.realpathSync.native(directory))
  } catch (error) {
    return `on.${event} step directory cannot be resolved: ${describe(error)}`
  }
  if (!inside) return `on.${event} step directory leads outside the worktree: ${directory}`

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
 * @param {IRepoGit} git
 * @param {string} root
 * @returns {Promise<{ top: string, common: string } | undefined>} undefined outside any repository
 */
async function locate(git, root) {
  if (!is_directory(root)) return undefined
  const output = await git.query(root, ['rev-parse', '--path-format=absolute', '--show-toplevel', '--git-common-dir'])
  if (output === undefined) return undefined
  const [top = '', common = ''] = output.split(/\r?\n/)
  return { top, common }
}

/**
 * The path under which the checkout still registers a worktree at `target`, whose directory may be
 * gone. Git resolves a path given to `worktree remove` only as far as it exists, so a symlinked
 * ancestor above a missing directory hides the match; the recorded path always finds it.
 *
 * @param {IRepoCheckout} checkout
 * @param {string} target
 * @returns {Promise<string | undefined>}
 */
async function registration(checkout, target) {
  const output = await checkout.git.run(checkout.root, ['worktree', 'list', '--porcelain'])
  const wanted = realPath(target)
  return output
    .split(/\r?\n/)
    .filter(line => line.startsWith('worktree '))
    .map(line => line.slice('worktree '.length))
    .find(listed => path.relative(realPath(listed), wanted) === '')
}

/**
 * The path with symlinks resolved through its deepest existing ancestor, which matches the real path
 * git recorded for a worktree even after the directories below it are gone.
 *
 * @param {string} file
 * @returns {string}
 */
function realPath(file) {
  const absolute = path.resolve(file)
  /** @type {string[]} */
  const missing = []
  for (let current = absolute; ; current = path.dirname(current)) {
    try {
      return path.join(fs.realpathSync.native(current), ...missing.toReversed())
    } catch {
      if (path.dirname(current) === current) return absolute
      missing.push(path.basename(current))
    }
  }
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
  const message = printable(detail === undefined ? `${branch}: ${status}` : `${branch}: ${status} (${detail})`)
  if (status === 'failed') reporter.error(message)
  else if (status === 'skipped') reporter.warn(message)
  else reporter.info(message)
}

/**
 * Text safe to print: control characters, including the escape that starts terminal sequences,
 * become U+FFFD, so git output or a remote message cannot drive the terminal.
 *
 * @param {string} text
 * @returns {string}
 */
function printable(text) {
  return text.replace(/\p{Cc}/gu, '\uFFFD')
}

/**
 * Hide the user information of every `scheme://` URL in `text`, which may carry a token. The
 * authority ends at the first `/`, `?`, `#`, whitespace, or quote, and its user information at
 * the last `@` before that. A match starts only where no scheme character precedes it, which
 * keeps the scan linear on long runs of letters and digits; the scheme may then begin with any
 * of those characters, so a URL glued to a digit or `.` is still recognized.
 *
 * @param {string} text
 * @returns {string}
 */
function redact(text) {
  return text.replace(/(?<![a-z0-9+.-])([a-z0-9+.-]+:\/\/)[^\s/?#'"]*@/gi, '$1***@')
}

/**
 * The most useful line of a failed command, safe to print: git's `fatal:` / `error:` line when
 * there is one. Credentials are hidden before the line is cut to {@link MAX_DETAIL} characters,
 * so a cut never splits a URL out of recognition.
 *
 * @param {unknown} error
 * @returns {string}
 */
function describe(error) {
  const { stderr, message } = /** @type {{ stderr?: unknown, message?: unknown }} */ (error ?? {})
  const lines = typeof stderr === 'string' ? stderr.split(/\r?\n/).filter(line => line.trim() !== '') : []
  const line = redact(lines.find(text => /^(fatal|error):/.test(text)) ?? lines.at(-1) ?? (typeof message === 'string' ? message : String(error)))
  return printable(line.length > MAX_DETAIL ? `${line.slice(0, MAX_DETAIL)}…` : line)
}
