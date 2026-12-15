#!/usr/bin/env node

/**
 * Theme management CLI with subcommands: apply, gen, toggle.
 */

import { XDG_CONFIG_NODE_ASSET_THEMES } from '#env'
import { Setting } from '#setting'
import { Command } from '#stl/commander'
import { Reporter } from '#stl/reporter'

import { apps } from './theme/config.mjs'
import {
  ThemeReloadError,
  gen_full_theme_name,
  gen_themes_per_app,
  load_theme_scheme,
  prepare_theme_per_app,
} from './theme/util.mjs'

/** @typedef {import("./theme/types.d.ts").IThemeScheme} IThemeScheme */
/** @typedef {import("./theme/types.d.ts").IReporter} IReporter */
/** @typedef {{ok: true, theme: string, scheme: IThemeScheme} | {ok: false}} IThemeToggleResult */
/**
 * `reload-failed`: the theme files were written, but an app failed to reload.
 * @typedef {'ok' | 'reload-failed' | 'failed'} IThemeOutcome
 */

/** @type {Record<IThemeOutcome, number>} */
const exitCodes = { ok: 0, failed: 1, 'reload-failed': 2 }

/** Silent reporter that suppresses all output */
const silentReporter = {
  debug() {},
  info() {},
  warn() {},
  error() {},
}

/**
 * Resolve one opposite-theme transition from the given theme.
 *
 * @param {IReporter} reporter
 * @param {string} theme
 * @param {(reporter: IReporter, theme: string) => Promise<IThemeScheme|undefined>} [loadScheme]
 * @return {Promise<IThemeToggleResult>}
 */
export async function resolveThemeToggle(
  reporter,
  theme,
  loadScheme = load_theme_scheme,
) {
  let scheme = await loadScheme(reporter, theme)
  if (!scheme) return { ok: false }
  theme = gen_full_theme_name(scheme.theme, scheme.variant)

  if (scheme.opposite) {
    theme = `${scheme.theme}-${scheme.opposite}`
    scheme = await loadScheme(reporter, theme)
    if (!scheme) return { ok: false }
  }

  return { ok: true, theme, scheme }
}

/**
 * @param {PromiseSettledResult<unknown>[]} results
 * @return {unknown[]}
 */
function rejectedReasons(results) {
  return results
    .filter(/** @type {(r: PromiseSettledResult<unknown>) => r is PromiseRejectedResult} */ (result => result.status === 'rejected'))
    .map(result => result.reason)
}

/**
 * Reload failures are warnings because the theme files were already written;
 * any other failure fails the whole operation.
 * @param {IReporter} reporter
 * @param {unknown[]} errors
 * @return {IThemeOutcome}
 */
function reportOutcome(reporter, errors) {
  for (const error of errors) {
    if (error instanceof ThemeReloadError) reporter.warn(error.message)
  }
  const failures = errors.filter(error => !(error instanceof ThemeReloadError))
  if (failures.length > 0) {
    // Pass each error separately; console inspection collapses nested errors
    // inside an array to `[Error]`.
    reporter.error('Errors encountered:', ...failures)
    return 'failed'
  }
  return errors.length > 0 ? 'reload-failed' : 'ok'
}

/**
 * @param {IReporter} reporter
 * @param {IThemeScheme} scheme
 * @param {typeof apps} [configuredApps]
 * @param {typeof prepare_theme_per_app} [prepareTheme]
 * @return {Promise<IThemeOutcome>}
 */
export async function applyThemeToApps(
  reporter,
  scheme,
  configuredApps = apps,
  prepareTheme = prepare_theme_per_app,
) {
  const preparedResults = await Promise.allSettled(
    configuredApps.map(app => prepareTheme(reporter, app, scheme)),
  )
  const preparationErrors = rejectedReasons(preparedResults)
  if (preparationErrors.length > 0) {
    reporter.error('Errors encountered:', ...preparationErrors)
    return 'failed'
  }

  const preparedApplications = preparedResults
    .filter(/** @type {(r: PromiseSettledResult<() => Promise<void>>) => r is PromiseFulfilledResult<() => Promise<void>>} */ (result => result.status === 'fulfilled'))
    .map(result => result.value)
  const applyResults = await Promise.allSettled(
    preparedApplications.map(apply => apply()),
  )
  return reportOutcome(reporter, rejectedReasons(applyResults))
}

/**
 * @param {IReporter} reporter
 * @param {typeof apps} [configuredApps]
 * @param {typeof gen_themes_per_app} [genThemes]
 * @return {Promise<IThemeOutcome>}
 */
export async function genThemesForApps(
  reporter,
  configuredApps = apps,
  genThemes = gen_themes_per_app,
) {
  const results = await Promise.allSettled(
    configuredApps.map(app => genThemes(reporter, app)),
  )
  return reportOutcome(reporter, rejectedReasons(results))
}

// ============================================================
// Handlers
// ============================================================

/**
 * Apply a theme to all configured applications.
 * @param {IReporter} reporter
 * @param {string} [theme] - Theme name to apply
 * @return {Promise<IThemeOutcome>}
 */
async function handleThemeApply(reporter, theme) {
  const setting = new Setting({ reporter })
  const data = await setting.load()
  theme = theme?.toLowerCase() || data.theme
  reporter.info('Applying theme:', theme)

  if (!XDG_CONFIG_NODE_ASSET_THEMES.includes(theme)) {
    reporter.error('Cannot find the given theme:', theme)
    return 'failed'
  }

  /** @type {IThemeScheme|undefined} */
  const scheme = await load_theme_scheme(reporter, theme)
  if (!scheme) return 'failed'
  const outcome = await applyThemeToApps(reporter, scheme)
  if (outcome === 'failed') return outcome

  data.theme = theme
  await setting.save(data)
  if (outcome === 'ok') reporter.info('Theme applied successfully')
  else reporter.warn('Theme applied, but some apps failed to reload')
  return outcome
}

/**
 * Generate theme files for all configured applications.
 * @param {IReporter} reporter
 * @return {Promise<IThemeOutcome>}
 */
async function handleThemeGen(reporter) {
  reporter.info('Generating theme files for all applications')
  const outcome = await genThemesForApps(reporter)
  if (outcome === 'ok') reporter.info('Theme files generated successfully')
  else if (outcome === 'reload-failed') reporter.warn('Theme files generated, but some apps failed to reload')
  return outcome
}

/**
 * Toggle from the current or specified theme to its opposite.
 * @param {IReporter} reporter
 * @param {string} [theme] - Theme name to toggle
 * @return {Promise<IThemeOutcome>}
 */
async function handleThemeToggle(reporter, theme) {
  const setting = new Setting({ reporter })
  const data = await setting.load()
  theme = theme?.toLowerCase() || data.theme
  reporter.info('Toggling theme from:', theme)

  if (!XDG_CONFIG_NODE_ASSET_THEMES.includes(theme)) {
    reporter.error('Cannot find the given theme:', theme)
    return 'failed'
  }

  const sourceTheme = theme
  const resolved = await resolveThemeToggle(reporter, sourceTheme)
  if (!resolved.ok) return 'failed'
  const { theme: targetTheme, scheme } = resolved
  if (targetTheme !== sourceTheme) {
    reporter.info('Switching to opposite theme:', targetTheme)
  }

  const outcome = await applyThemeToApps(reporter, scheme)
  if (outcome === 'failed') return outcome

  data.theme = targetTheme
  await setting.save(data)
  if (outcome === 'ok') reporter.info('Theme toggled successfully')
  else reporter.warn('Theme toggled, but some apps failed to reload')
  return outcome
}

// ============================================================
// CLI
// ============================================================

if (process.argv[1] === import.meta.filename) {
  // Check for --silent flag early and filter it from argv
  const rawArgv = process.argv.slice(2)
  const isSilent = rawArgv.includes('--silent') || rawArgv.includes('-s')
  const argv = rawArgv.filter(arg => arg !== '--silent' && arg !== '-s')
  const reporter = isSilent ? silentReporter : new Reporter({ prefix: 'theme' })

  const applyCmd = new Command({ name: 'apply', description: 'Apply a theme to all configured applications.' })
    .argument({ name: 'theme', kind: 'optional', description: 'Theme name to apply' })
    .action(async ({ args }) => {
      process.exitCode = exitCodes[await handleThemeApply(
        reporter,
        /** @type {string | undefined} */ (args.theme),
      )]
    })

  const genCmd = new Command({ name: 'generate', description: 'Generate theme files for all configured applications.' })
    .action(async () => {
      process.exitCode = exitCodes[await handleThemeGen(reporter)]
    })

  const toggleCmd = new Command({ name: 'toggle', description: 'Toggle to the opposite theme.' })
    .argument({ name: 'theme', kind: 'optional', description: 'Theme name to toggle' })
    .action(async ({ args }) => {
      process.exitCode = exitCodes[await handleThemeToggle(
        reporter,
        /** @type {string | undefined} */ (args.theme),
      )]
    })

  const cmd = new Command({ name: 'theme', description: 'Theme management CLI.', help: true })
    .option({ long: 'silent', short: 's', type: 'boolean', description: 'Suppress all output' })
    .subcommand('apply', applyCmd)
    .subcommand('generate', genCmd)
    .subcommand('gen', genCmd)
    .subcommand('toggle', toggleCmd)

  await cmd.run({ argv, envs: /** @type {Record<string, string>} */ (process.env), reporter })
}
