import { randomUUID } from 'node:crypto'
import { existsSync } from 'node:fs'
import fs from 'node:fs/promises'
import path from 'node:path'

import {
  IS_NIX,
  IS_OSX,
  IS_WIN,
  IS_WSL,
  XDG_CONFIG_NODE_ASSET_THEME_SCHEME_DIR,
  XDG_CONFIG_NODE_ASSET_THEME_TEMPLATE_DIR,
  XDG_CONFIG_NODE_ASSET_THEMES,
} from '#env'
import { compositeHex, hex2ansi256 } from '#util/color'

/** @typedef {import('./types.d.ts').IAppConfig} IAppConfig */
/** @typedef {import('./types.d.ts').IAppConfigWithLocal} IAppConfigWithLocal */
/** @typedef {import('./types.d.ts').IReporter} IReporter */
/** @typedef {import('./types.d.ts').IThemeScheme} IThemeScheme */

/**
 * @param {string} theme
 * @param {string|undefined|null} variant
 * @return {string}
 */
export function gen_full_theme_name(theme, variant) {
  return variant ? `${theme}-${variant}` : theme
}

const templateSegmentPattern = /^[a-z0-9]+(?:-[a-z0-9]+)*$/

/**
 * Resolve an app template by theme family, falling back to the app default.
 * @param {Pick<IAppConfig, 'name'>} app
 * @param {Pick<IThemeScheme, 'theme'>} scheme
 * @param {string} [templateRoot]
 * @return {string}
 */
export function resolve_app_template_filepath(
  app,
  scheme,
  templateRoot = XDG_CONFIG_NODE_ASSET_THEME_TEMPLATE_DIR,
) {
  for (const [kind, segment] of [['app', app.name], ['theme family', scheme.theme]]) {
    if (!templateSegmentPattern.test(segment)) {
      throw new Error(`Invalid ${kind} template path segment: ${segment}`)
    }
  }

  const templateDir = path.join(templateRoot, app.name)
  const candidates = [
    path.join(templateDir, `${scheme.theme}.hbs`),
    path.join(templateDir, 'default.hbs'),
  ]
  const filepath = candidates.find(candidate => existsSync(candidate))
  if (filepath) return filepath

  throw new Error(
    `Cannot find the template for app "${app.name}" and theme family "${scheme.theme}". ` +
    `Tried: ${candidates.join(', ')}`,
  )
}

/**
 * Render `{{expression}}` placeholders as JavaScript expressions.
 *
 * Rejects when any expression throws or evaluates to `undefined` / `null`; the
 * error lists every distinct failed expression. Other falsy values such as `0`,
 * `false`, and `''` render as text.
 *
 * @param {string} template
 * @param {IThemeScheme} scheme
 * @return {Promise<string>}
 */
export async function render_template(template, scheme) {
  const name = scheme.variant ? scheme.theme + '-' + scheme.variant : scheme.theme
  const uuid = scheme.uuid
  const theme = scheme.theme
  const variant = scheme.variant
  const opposite = scheme.opposite
  const darken = scheme.darken

  const catppuccin = scheme.palette.catppuccin
  const gruvbox = scheme.palette.gruvbox
  const kanagawa = scheme.palette.kanagawa
  const rosepine = scheme.palette.rosepine
  const tokyonight = scheme.palette.tokyonight
  const vsc = scheme.palette.vsc
  const unified = scheme.palette.unified
  /** @type {Record<string, unknown>} */
  const palette = { catppuccin, gruvbox, kanagawa, rosepine, tokyonight, vsc, unified }
  const schemes = Object.keys(palette)

  const c256 = hex2ansi256

  /** @type {Set<string>} */
  const failures = new Set()
  const content = template
    .replace(/\\{3}\n[ \t ]*/g, '')
    .replace(/\{{2}([^\n]+?)\}{2}/g, (source, expression) => {
      try {
        const fn = new Function(
          'name',
          'IS_OSX',
          'IS_WIN',
          'IS_NIX',
          'IS_WSL',
          'uuid',
          'theme',
          'variant',
          'opposite',
          'darken',
          'palette',
          'c256',
          'compositeHex',
          ...schemes,
          `return (${expression})`,
        )
        const result = fn(
          name,
          IS_OSX,
          IS_WIN,
          IS_NIX,
          IS_WSL,
          uuid,
          theme,
          variant,
          opposite,
          darken,
          palette,
          c256,
          compositeHex,
          ...schemes.map(t => palette[t]),
        )
        if (result !== undefined && result !== null) return result
        failures.add(`${source} evaluated to ${result}`)
      } catch (error) {
        failures.add(`${source} threw ${error}`)
      }
      return source
    })

  if (failures.size > 0) {
    throw new Error(`Unresolved template expressions for ${name}:\n  ${[...failures].join('\n  ')}`)
  }
  return content
}

/**
 * Load a scheme and resolve its `{{swatch}}` references against the native palettes.
 * Reports and returns undefined when the file is missing, is not valid JSON, or
 * references a swatch that does not exist.
 *
 * @param {Pick<IReporter, 'error'>} reporter
 * @param {string} theme
 * @param {string} [schemeDir]
 * @return {Promise<IThemeScheme|undefined>}
 */
export async function load_theme_scheme(
  reporter,
  theme,
  schemeDir = XDG_CONFIG_NODE_ASSET_THEME_SCHEME_DIR,
) {
  const filepath = path.join(schemeDir, `${theme}.json`)
  if (!existsSync(filepath)) {
    reporter.error('Unknown theme.', { theme })
    return
  }
  const content = await fs.readFile(filepath, 'utf8')
  /** @type {Set<string>} */
  const unresolved = new Set()
  try {
    const scheme = JSON.parse(content)

    /** @type {Record<string, string>} */
    let data = {}
    for (const key of Object.keys(scheme.palette)) {
      if (key !== 'unified') {
        data = { ...data, ...scheme.palette[key] }
      }
    }
    const resolvedContent = content.replaceAll(
      /\{{2}([\w]+)\}{2}/g,
      (source, key) => {
        if (Object.hasOwn(data, key) && data[key]) return data[key]
        unresolved.add(key)
        return source
      },
    )
    if (unresolved.size === 0) return JSON.parse(resolvedContent)
  } catch (error) {
    reporter.error('Bad scheme, not a valid json.', { theme, filepath, content })
    return
  }
  // A typo would otherwise reach every app config as a literal `{{name}}` color.
  reporter.error('Unresolved swatch references in scheme.', { theme, filepath, references: [...unresolved] })
}

/**
 * Render an app theme from its resolved template, adding app and template context to failures.
 * @param {IAppConfig} app
 * @param {IThemeScheme} scheme
 * @return {Promise<string>}
 */
async function render_app_theme(app, scheme) {
  const template_filepath = resolve_app_template_filepath(app, scheme)
  const template = await fs.readFile(template_filepath, 'utf8')
  try {
    return await app.render(app, template, scheme)
  } catch (error) {
    const theme = gen_full_theme_name(scheme.theme, scheme.variant)
    throw new Error(
      `Failed to render theme ${theme} for app ${app.name}: ${template_filepath}`,
      { cause: error },
    )
  }
}

/**
 * Replace a file through a same-directory rename so readers never see partial content.
 *
 * Writes through a symlink to its target, keeps existing permission bits, and
 * creates missing files and parents with 0o644 under the process umask. The file
 * is replaced even when its content is unchanged: re-applying a theme relies on
 * that update to make file-watching apps reload.
 *
 * @param {string} filepath
 * @param {string} content
 * @return {Promise<void>}
 */
export async function write_file_atomic(filepath, content) {
  let target = filepath
  /** @type {number|undefined} */
  let mode
  try {
    target = await fs.realpath(filepath)
    mode = (await fs.stat(target)).mode & 0o777
  } catch (error) {
    if (/** @type {NodeJS.ErrnoException} */ (error).code !== 'ENOENT') throw error
  }

  await fs.mkdir(path.dirname(target), { recursive: true })
  const temporary = path.join(
    path.dirname(target),
    `.${path.basename(target)}.${randomUUID()}.tmp`,
  )
  try {
    await fs.writeFile(temporary, content, { flag: 'wx', mode: mode ?? 0o644 })
    // Creation applies umask; restore an existing file's exact permission bits.
    if (mode !== undefined) await fs.chmod(temporary, mode)
    await fs.rename(temporary, target)
  } catch (error) {
    await fs.rm(temporary, { force: true })
    throw error
  }
}

/** A best-effort reload that failed after the app's theme files were written. */
export class ThemeReloadError extends Error {
  /**
   * @param {string} app
   * @param {unknown} cause
   */
  constructor(app, cause) {
    super(`Failed to reload ${app}: ${describe_reload_failure(cause)}`, { cause })
    this.name = 'ThemeReloadError'
  }
}

/** @param {unknown} error */
function describe_reload_failure(error) {
  if (!(error instanceof Error)) return String(error)
  // exec attaches the command's captured output to its rejection.
  const { stderr, stdout } = /** @type {{ stderr?: unknown, stdout?: unknown }} */ (error)
  const output = [stderr, stdout].find(value => typeof value === 'string' && value.trim() !== '')
  return output ? `${error.message}\n${output}` : error.message
}

/**
 * Run a best-effort reload after the app's theme files are written.
 *
 * A missing command means the app is not installed, so it is skipped. Any other
 * failure rejects with ThemeReloadError: apply and gen keep the written files,
 * report the cause, and exit with 2.
 *
 * @param {Pick<IAppConfig, 'name'>} app
 * @param {() => Promise<unknown>} reload
 * @return {Promise<void>}
 */
export async function reload_app(app, reload) {
  try {
    await reload()
  } catch (error) {
    if (/** @type {NodeJS.ErrnoException} */ (error).code === 'ENOENT') return
    throw new ThemeReloadError(app.name, error)
  }
}

/**
 * @param {IReporter} reporter
 * @param {IAppConfig} app
 * @param {IThemeScheme} scheme
 * @return {Promise<() => Promise<void>>}
 */
export async function prepare_theme_per_app(reporter, app, scheme) {
  if (!app.active(app)) return async () => {}

  /** @type {string|undefined} */
  let content
  if (app.local) {
    content = await render_app_theme(app, scheme)
    await app.prepare?.(/** @type {IAppConfigWithLocal} */ (app), content, scheme, reporter)
  }

  return async () => {
    if (app.local && content !== undefined) {
      if (app.apply) {
        await app.apply(/** @type {IAppConfigWithLocal} */ (app), content, scheme, reporter)
      } else {
        await write_file_atomic(path.resolve(app.home, app.local), content)
      }
    }

    await app.after_apply?.(app, scheme, reporter)
  }
}

/**
 * Generate every scheme for an app; rejects with an AggregateError after all schemes settle.
 * @param {IReporter} reporter
 * @param {IAppConfig} app
 * @param {(reporter: IReporter, theme: string) => Promise<IThemeScheme|undefined>} [loadScheme]
 * @return {Promise<void>}
 */
export async function gen_themes_per_app(reporter, app, loadScheme = load_theme_scheme) {
  if (!app.active(app)) return

  const tasks_gen_theme = XDG_CONFIG_NODE_ASSET_THEMES.map(theme => gen_theme(theme))
  const results = await Promise.allSettled(tasks_gen_theme)
  const errors = results
    .filter(result => result.status === 'rejected')
    .map(result => result.reason)
  if (errors.length > 0) {
    throw new AggregateError(errors, `Failed to generate themes for app: ${app.name}`)
  }
  await app.after_gen?.(app, reporter)

  /**
   * @param {string} theme
   * @return {Promise<void>}
   */
  async function gen_theme(theme) {
    /** @type {IThemeScheme|undefined} */
    const scheme = await loadScheme(reporter, theme)
    if (!scheme) throw new Error(`Cannot load theme scheme: ${theme}`)

    const content = await render_app_theme(app, scheme)

    if (app.themes) {
      const THEME_HOME = path.resolve(app.home, app.themes)
      await write_file_atomic(path.resolve(THEME_HOME, `${theme}${app.extname}`), content)
    }
  }
}
