#!/usr/bin/env node

/**
 * Sync the application worktrees listed in asset/repo.json for one edition.
 */

/** @import { IEdition } from '#setting' */
/** @import { IReporter } from '#stl/reporter' */
/** @import { IRepoSyncStatus } from '#cli/repo/sync' */

import fs from 'node:fs/promises'
import path from 'node:path'
import { parseRepoManifest, selectRepoWorktrees } from '#cli/repo/manifest'
import { clearLocalGitEnv, syncRepoWorktrees } from '#cli/repo/sync'
import { HOME, XDG_CONFIG_HOME, XDG_CONFIG_HOME_NODE, XDG_CONFIG_NODE_ASSET_DIR } from '#env'
import { EDITIONS } from '#setting'
import { Command } from '#stl/commander'
import { Reporter } from '#stl/reporter'

export const REPO_MANIFEST_PATH = path.join(XDG_CONFIG_NODE_ASSET_DIR, 'repo.json')

/** @type {readonly IRepoSyncStatus[]} */
const SUMMARY_ORDER = ['created', 'updated', 'synced', 'skipped', 'failed']

/**
 * Sync this checkout's worktrees for one edition.
 *
 * @param {IReporter} reporter
 * @param {IEdition} edition
 * @returns {Promise<boolean>} whether every selected branch synced or only warned
 */
export async function handleRepoSync(reporter, edition) {
  const manifest = parseRepoManifest(await fs.readFile(REPO_MANIFEST_PATH, 'utf8'))
  const worktrees = selectRepoWorktrees(manifest, edition, { HOME, XDG_CONFIG_HOME })
  await clearLocalGitEnv(reporter, XDG_CONFIG_HOME_NODE)
  const results = await syncRepoWorktrees({
    reporter,
    checkout: XDG_CONFIG_HOME_NODE,
    remote: manifest.remote,
    main: manifest.main,
    worktrees,
  })

  const summary = SUMMARY_ORDER.flatMap(status => {
    const count = results.filter(result => result.status === status).length
    return count === 0 ? [] : [`${count} ${status}`]
  }).join(', ')
  const succeeded = results.every(result => result.status !== 'failed')
  if (succeeded) reporter.info(`${edition}: ${summary || 'no branches'}`)
  else reporter.error(`${edition}: ${summary}`)
  return succeeded
}

if (process.argv[1] === import.meta.filename) {
  const reporter = new Reporter({ prefix: 'repo' })

  const syncCmd = new Command({
    name: 'sync',
    description: 'Create or fast-forward the worktrees of one edition and run their hooks.',
  })
    .option({
      long: 'edition',
      short: 'e',
      type: 'string',
      required: true,
      choices: [...EDITIONS],
      description: 'Edition whose worktrees to sync',
    })
    .action(async ({ opts }) => {
      process.exitCode = (await handleRepoSync(reporter, /** @type {IEdition} */ (opts.edition))) ? 0 : 1
    })

  const cmd = new Command({ name: 'repo', description: 'Worktrees of this checkout.', help: true })
    .subcommand('sync', syncCmd)

  await cmd.run({ argv: process.argv.slice(2), envs: /** @type {Record<string, string>} */ (process.env), reporter })
}
