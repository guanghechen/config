import { existsSync } from 'node:fs'
import fs from 'node:fs/promises'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

import {
  PLATFORM,
  XDG_CONFIG_NODE_ASSET_THEMES,
  XDG_CONFIG_NODE_SETTING_LOCAL,
  XDG_CONFIG_NODE_SETTING_LOCAL_PS1,
} from '#env'
import {
  parse as parseEnv,
  stringify as stringifyEnv,
  stringifyPs1 as stringifyEnvPs1,
} from '#stl/env'
import { Reporter } from '#stl/reporter'

/** @typedef {import('#stl/reporter').IReporter} IReporter */

/**
 * @typedef {'nix' | 'nix-remote' | 'osx' | 'win'} IEdition
 */

/**
 * @typedef {'latest' | 'nightly' | 'manual'} IAppEdition
 */

/**
 * @typedef {Object} ISettingData
 * @property {number} app_edition_node - Preferred Node.js major version
 * @property {IAppEdition} app_edition_nvim - Neovim edition
 * @property {IAppEdition} app_edition_tmux - Tmux edition
 * @property {string} app_python_env - Python conda environment name
 * @property {IEdition} edition - Global edition
 * @property {string} theme - Current theme name
 */

/**
 * @typedef {Object} ISettingProps
 * @property {IReporter} [reporter]
 * @property {string} [bashPath] - Local overrides sourced by bash; defaults to env/setting.local.bash
 * @property {string} [ps1Path] - Local overrides dot-sourced by PowerShell; defaults to env/setting.local.ps1
 */

/**
 * Every edition, in the order CLIs present them.
 * @type {readonly IEdition[]}
 */
export const EDITIONS = ['nix', 'nix-remote', 'osx', 'win']

/** @type {Set<IEdition>} */
const VALID_EDITIONS = new Set(EDITIONS)

/** @type {Set<IAppEdition>} */
const VALID_APP_EDITIONS = new Set(['latest', 'nightly', 'manual'])

const ENV_KEY_PATTERN = /^[A-Z][A-Z0-9_]*$/
// A leading `-` or `.` would make conda read the name as an option or a path.
const PYTHON_ENV_PATTERN = /^\w[\w.-]*$/

/**
 * Accepted values per setting. Shells source the saved files, so string settings
 * are limited to plain tokens that need no shell quoting.
 * @type {Record<keyof ISettingData, (value: unknown) => boolean>}
 */
const VALIDATORS = {
  app_edition_node: value => Number.isInteger(value) && /** @type {number} */ (value) > 0,
  app_edition_nvim: value => VALID_APP_EDITIONS.has(/** @type {IAppEdition} */ (value)),
  app_edition_tmux: value => VALID_APP_EDITIONS.has(/** @type {IAppEdition} */ (value)),
  app_python_env: value => typeof value === 'string' && PYTHON_ENV_PATTERN.test(value),
  edition: value => VALID_EDITIONS.has(/** @type {IEdition} */ (value)),
  theme: value => typeof value === 'string' && XDG_CONFIG_NODE_ASSET_THEMES.includes(value),
}

const DEFAULT_APP_EDITION_NODE = 24
const DEFAULT_APP_PYTHON_ENV = 'lemon'

/** @type {IReporter} */
const defaultReporter = new Reporter({ prefix: 'setting' })

/** @param {unknown} value */
const trim = value => (typeof value === 'string' ? value.trim() : value)

export class Setting {
  /** @type {IReporter} */
  #reporter
  /** @type {string} */
  #bashPath
  /** @type {string} */
  #ps1Path

  /** @param {ISettingProps} [props] */
  constructor(props) {
    this.#reporter = props?.reporter ?? defaultReporter
    this.#bashPath = props?.bashPath ?? XDG_CONFIG_NODE_SETTING_LOCAL
    this.#ps1Path = props?.ps1Path ?? XDG_CONFIG_NODE_SETTING_LOCAL_PS1
  }

  /** @returns {ISettingData} */
  #defaults() {
    /** @type {ISettingData} */
    const result = {
      app_edition_node: DEFAULT_APP_EDITION_NODE,
      app_edition_nvim: 'latest',
      app_edition_tmux: 'latest',
      app_python_env: DEFAULT_APP_PYTHON_ENV,
      edition: 'nix',
      theme: 'vsc-dark-modern',
    }
    switch (PLATFORM) {
      case 'osx':
        result.edition = 'osx'
        result.app_edition_nvim = 'manual'
        break
      case 'win':
        result.edition = 'win'
        break
      case 'wsl':
        result.edition = 'nix'
        result.app_edition_nvim = 'manual'
        break
      case 'nix':
        result.edition = 'nix'
        result.app_edition_nvim = 'manual'
        break
      default:
        break
    }
    return result
  }

  /**
   * Keep each valid stored value; invalid ones fall back to the defaults with a warning.
   * @param {unknown} data
   * @returns {ISettingData}
   */
  #normalize(data) {
    const result = this.#defaults()
    if (!data || typeof data !== 'object') return result

    const obj = /** @type {Record<string, unknown>} */ (data)
    for (const [key, isValid] of Object.entries(VALIDATORS)) {
      const value = trim(obj[key])
      if (isValid(value)) {
        /** @type {Record<string, unknown>} */ (result)[key] = value
      } else if (value !== undefined && value !== '') {
        // The next save persists the default, so make the dropped value visible.
        this.#reporter.warn(`Ignoring invalid ${key} in ${this.#bashPath}:`, value)
      }
    }
    return result
  }

  /** @returns {Promise<ISettingData>} */
  async load() {
    if (!existsSync(this.#bashPath)) return this.#defaults()
    try {
      const content = await fs.readFile(this.#bashPath, 'utf8')
      const env = parseEnv(content)
      return this.#normalize({
        app_edition_node: env.GHC_APP_EDITION_NODE,
        app_edition_nvim: env.GHC_APP_EDITION_NVIM,
        app_edition_tmux: env.GHC_APP_EDITION_TMUX,
        app_python_env: env.GHC_APP_PYTHON_ENV,
        edition: env.GHC_EDITION,
        theme: env.GHC_THEME,
      })
    } catch {
      this.#reporter.error('Failed to load', this.#bashPath)
      return this.#defaults()
    }
  }

  /**
   * Merge explicit values into the stored settings and write both shell formats.
   * Rejects an invalid value instead of silently keeping the previous one.
   * @param {Partial<ISettingData>} patch
   * @returns {Promise<void>}
   */
  async save(patch) {
    const data = await this.load()
    for (const [key, raw] of Object.entries(patch)) {
      if (raw === undefined) continue
      const value = trim(raw)
      if (!Object.hasOwn(VALIDATORS, key) || !VALIDATORS[/** @type {keyof ISettingData} */ (key)](value)) {
        throw new Error(`Invalid setting ${key}: ${typeof raw === 'string' ? JSON.stringify(raw) : String(raw)}`)
      }
      /** @type {Record<string, unknown>} */ (data)[key] = value
    }

    const envData = {
      GHC_APP_EDITION_NODE: data.app_edition_node,
      GHC_APP_EDITION_NVIM: data.app_edition_nvim,
      GHC_APP_EDITION_TMUX: data.app_edition_tmux,
      GHC_APP_PYTHON_ENV: data.app_python_env,
      GHC_EDITION: data.edition,
      GHC_THEME: data.theme,
    }

    for (const key of Object.keys(envData)) {
      if (!ENV_KEY_PATTERN.test(key)) {
        throw new Error(`Invalid env key "${key}": must match [A-Z][A-Z0-9_]*`)
      }
    }

    await Promise.all([
      fs.writeFile(this.#bashPath, stringifyEnv(envData, { exportPrefix: true }), 'utf8'),
      fs.writeFile(this.#ps1Path, stringifyEnvPs1(envData), 'utf8'),
    ])
  }

  /**
   * @template {keyof ISettingData} K
   * @param {K} key
   * @returns {Promise<ISettingData[K]>}
   */
  async get(key) {
    const data = await this.load()
    return data[key]
  }

  /**
   * @template {keyof ISettingData} K
   * @param {K} key
   * @param {ISettingData[K]} value
   * @returns {Promise<boolean>}
   */
  async set(key, value) {
    if (!Object.hasOwn(VALIDATORS, key) || !VALIDATORS[key](trim(value))) return false
    await this.save({ [key]: value })
    return true
  }
}

// CLI entry
const selfPath = fileURLToPath(import.meta.url)
if (process.argv[1] && path.resolve(process.argv[1]) === path.resolve(selfPath)) {
  const reporter = new Reporter({ prefix: 'setting' })
  const setting = new Setting({ reporter })
  const args = process.argv.slice(2)

  /** @param {string} flag */
  const getArg = flag => {
    const i = args.indexOf(flag)
    if (i !== -1 && args[i + 1]) return args[i + 1]
    const match = args.find(a => a.startsWith(`${flag}=`))
    return match ? match.slice(flag.length + 1) : undefined
  }

  const edition = /** @type {IEdition | undefined} */ (getArg('--set-edition'))
  const theme = getArg('--set-theme')
  const app_edition_tmux = /** @type {IAppEdition | undefined} */ (getArg('--set-tmux-edition'))
  const app_edition_nvim = /** @type {IAppEdition | undefined} */ (getArg('--set-nvim-edition'))

  if (edition || theme || app_edition_tmux || app_edition_nvim) {
    await setting.save({ edition, theme, app_edition_tmux, app_edition_nvim })
  }

  if (args.includes('--print-edition')) {
    const data = await setting.load()
    process.stdout.write(`${data.edition}\n`)
  }
  if (args.includes('--print-theme')) {
    const data = await setting.load()
    process.stdout.write(`${data.theme}\n`)
  }
  if (args.includes('--print')) {
    const data = await setting.load()
    process.stdout.write(JSON.stringify(data, null, 2) + '\n')
  }
}
