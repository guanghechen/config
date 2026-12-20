/**
 * Worktree manifest parsing and edition selection. Pure: callers pass the manifest text and the
 * path variables, so every validation error surfaces before any Git command runs.
 */

/** @import { IEdition } from '#setting' */

import path from 'node:path'
import { EDITIONS } from '#setting'

/**
 * A hook step: a command run at the worktree root, or one run in a directory inside it.
 * @typedef {string | { readonly cwd: string, readonly run: string }} IRepoStep
 */

/** @typedef {'changed' | 'synced'} IRepoEvent */

/** @typedef {Readonly<Record<IRepoEvent, readonly IRepoStep[]>>} IRepoHooks */

/**
 * @typedef {Object} IRepoBranch
 * @property {string} branch
 * @property {readonly IEdition[]} editions
 * @property {string | undefined} location - Path pattern replacing the manifest template
 * @property {IRepoHooks} on
 */

/**
 * @typedef {Object} IRepoManifest
 * @property {string} template - Path pattern shared by every branch without a location
 * @property {readonly IRepoBranch[]} branches
 */

/**
 * A branch selected for one edition, with its resolved absolute path.
 * @typedef {Object} IRepoWorktree
 * @property {string} branch
 * @property {string} path
 * @property {IRepoHooks} on
 */

/**
 * Values for the path variables besides `${BRANCH}`.
 * @typedef {Object} IRepoPathVars
 * @property {string} HOME
 * @property {string} XDG_CONFIG_HOME
 */

/** @type {readonly IRepoEvent[]} */
const EVENTS = ['changed', 'synced']
const VARIABLES = ['HOME', 'XDG_CONFIG_HOME', 'BRANCH']
const VARIABLE_PATTERN = /\$\{([^}]*)\}/g
// Branch names become path components through ${BRANCH}, so each segment must be a plain name.
const BRANCH_SEGMENT = /^[A-Za-z0-9_][A-Za-z0-9._-]*$/

/**
 * Validate the manifest text.
 *
 * @param {string} text
 * @returns {IRepoManifest}
 */
export function parseRepoManifest(text) {
  /** @type {unknown} */
  let data
  try {
    data = JSON.parse(text)
  } catch (error) {
    throw invalid('manifest', `is not JSON: ${/** @type {Error} */ (error).message}`)
  }

  const manifest = readRecord(data, 'manifest', ['template', 'branches'])
  const template = readPattern(manifest.template, 'template')
  if (!Array.isArray(manifest.branches)) throw invalid('branches', 'must be an array')

  const seen = new Set()
  const branches = manifest.branches.map((value, index) => {
    const at = `branches[${index}]`
    const entry = readRecord(value, at, ['branch', 'editions', 'location', 'on'])
    const branch = readBranchName(entry.branch, `${at}.branch`)
    if (seen.has(branch)) throw invalid(`${at}.branch`, `repeats ${branch}`)
    seen.add(branch)
    return {
      branch,
      editions: readEditions(entry.editions, `${at}.editions`),
      location: entry.location === undefined ? undefined : readPattern(entry.location, `${at}.location`),
      on: readHooks(entry.on, `${at}.on`),
    }
  })
  return { template, branches }
}

/**
 * Pick the branches of one edition in manifest order and resolve their paths.
 *
 * @param {IRepoManifest} manifest
 * @param {IEdition} edition
 * @param {IRepoPathVars} vars
 * @returns {IRepoWorktree[]}
 */
export function selectRepoWorktrees(manifest, edition, vars) {
  const worktrees = manifest.branches
    .filter(entry => entry.editions.includes(edition))
    .map(entry => ({
      branch: entry.branch,
      path: resolvePattern(entry.location ?? manifest.template, { ...vars, BRANCH: entry.branch }, entry.branch),
      on: entry.on,
    }))

  // Equal or nested paths would place one worktree inside another.
  for (const [index, worktree] of worktrees.entries()) {
    for (const other of worktrees.slice(index + 1)) {
      if (contains(worktree.path, other.path) || contains(other.path, worktree.path)) {
        throw new Error(
          `Invalid repo manifest: ${worktree.branch} (${worktree.path}) and ${other.branch} (${other.path}) overlap`,
        )
      }
    }
  }
  return worktrees
}

/**
 * @param {string} at
 * @param {string} message
 * @returns {Error}
 */
function invalid(at, message) {
  return new Error(`Invalid repo manifest: ${at} ${message}`)
}

/**
 * @param {unknown} value
 * @param {string} at
 * @param {readonly string[]} keys - Every allowed field
 * @returns {Record<string, unknown>}
 */
function readRecord(value, at, keys) {
  if (typeof value !== 'object' || value === null || Array.isArray(value)) throw invalid(at, 'must be an object')
  const record = /** @type {Record<string, unknown>} */ (value)
  const unknown = Object.keys(record).find(key => !keys.includes(key))
  if (unknown !== undefined) throw invalid(at, `has unknown field ${unknown}`)
  return record
}

/**
 * @param {unknown} value
 * @param {string} at
 * @returns {string}
 */
function readText(value, at) {
  if (typeof value !== 'string' || value.trim() === '') throw invalid(at, 'must be a non-empty string')
  return value
}

/**
 * @param {unknown} value
 * @param {string} at
 * @returns {string}
 */
function readPattern(value, at) {
  const pattern = readText(value, at)
  for (const [, name] of pattern.matchAll(VARIABLE_PATTERN)) {
    if (!VARIABLES.includes(name)) throw invalid(at, `uses unknown variable \${${name}}`)
  }
  return pattern
}

/**
 * @param {unknown} value
 * @param {string} at
 * @returns {string}
 */
function readBranchName(value, at) {
  const name = readText(value, at)
  const plain = name
    .split('/')
    .every(segment => BRANCH_SEGMENT.test(segment) && !segment.endsWith('.') && !segment.endsWith('.lock'))
  if (!plain || name.includes('..')) throw invalid(at, `is not a plain branch name: ${name}`)
  return name
}

/**
 * @param {unknown} value
 * @param {string} at
 * @returns {IEdition[]}
 */
function readEditions(value, at) {
  if (!Array.isArray(value) || value.length === 0) throw invalid(at, 'must be a non-empty array')
  const editions = value.map((edition, index) => {
    if (!(/** @type {readonly unknown[]} */ (EDITIONS)).includes(edition)) {
      throw invalid(`${at}[${index}]`, `must be one of ${EDITIONS.join(', ')}`)
    }
    return /** @type {IEdition} */ (edition)
  })
  if (new Set(editions).size !== editions.length) throw invalid(at, 'repeats an edition')
  return editions
}

/**
 * @param {unknown} value
 * @param {string} at
 * @returns {IRepoHooks}
 */
function readHooks(value, at) {
  /** @type {Record<IRepoEvent, readonly IRepoStep[]>} */
  const hooks = { changed: [], synced: [] }
  if (value === undefined) return hooks

  const record = readRecord(value, at, EVENTS)
  for (const event of EVENTS) {
    const steps = record[event]
    if (steps === undefined) continue
    if (!Array.isArray(steps) || steps.length === 0) throw invalid(`${at}.${event}`, 'must be a non-empty array')
    hooks[event] = steps.map((step, index) => readStep(step, `${at}.${event}[${index}]`))
  }
  return hooks
}

/**
 * @param {unknown} value
 * @param {string} at
 * @returns {IRepoStep}
 */
function readStep(value, at) {
  if (typeof value === 'string') return readText(value, at)

  const step = readRecord(value, at, ['cwd', 'run'])
  const cwd = readText(step.cwd, `${at}.cwd`)
  const normalized = path.normalize(cwd)
  if (path.isAbsolute(cwd) || normalized === '..' || normalized.startsWith(`..${path.sep}`)) {
    throw invalid(`${at}.cwd`, `must stay inside the worktree: ${cwd}`)
  }
  return { cwd, run: readText(step.run, `${at}.run`) }
}

/**
 * @param {string} pattern
 * @param {Readonly<Record<string, string>>} vars
 * @param {string} branch
 * @returns {string}
 */
function resolvePattern(pattern, vars, branch) {
  const resolved = pattern.replace(VARIABLE_PATTERN, (_, /** @type {string} */ name) => vars[name])
  if (!path.isAbsolute(resolved)) {
    throw new Error(`Invalid repo manifest: ${branch} resolves to a relative path: ${resolved}`)
  }
  return path.normalize(resolved)
}

/**
 * Whether `child` is `parent` itself or lies inside it.
 *
 * @param {string} parent
 * @param {string} child
 * @returns {boolean}
 */
function contains(parent, child) {
  const relative = path.relative(parent, child)
  return relative === '' || (relative !== '..' && !relative.startsWith(`..${path.sep}`) && !path.isAbsolute(relative))
}
