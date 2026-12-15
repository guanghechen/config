import assert from 'node:assert/strict'
import fs from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { describe, it } from 'node:test'

import { XDG_CONFIG_NODE_ASSET_THEMES } from '#env'
import { apps } from './config.mjs'
import { gen_themes_per_app, load_theme_scheme, resolve_app_template_filepath } from './util.mjs'

const reporter = {
  debug() {},
  info() {},
  warn() {},
  error(/** @type {unknown} */ message) { throw new Error(String(message)) },
}
const pi = apps.find(app => app.name === 'pi')

// Pi 1.10 theme.schema.json: objects are strict, so unknown keys make the theme invalid.
const fields = ['$schema', 'name', 'appearance', 'vars', 'colors', 'export']
const requiredColors = [
  'accent', 'border', 'borderAccent', 'borderMuted', 'success', 'error', 'warning', 'muted', 'dim',
  'text', 'thinkingText', 'selectedBg', 'userMessageBg', 'userMessageText', 'customMessageBg',
  'customMessageText', 'customMessageLabel', 'toolPendingBg', 'toolSuccessBg', 'toolErrorBg',
  'toolTitle', 'toolOutput', 'mdHeading', 'mdLink', 'mdLinkUrl', 'mdCode', 'mdCodeBlock',
  'mdCodeBlockBorder', 'mdQuote', 'mdQuoteBorder', 'mdHr', 'mdListBullet', 'toolDiffAdded',
  'toolDiffRemoved', 'toolDiffContext', 'syntaxComment', 'syntaxKeyword', 'syntaxFunction',
  'syntaxVariable', 'syntaxString', 'syntaxNumber', 'syntaxType', 'syntaxOperator',
  'syntaxPunctuation', 'thinkingOff', 'thinkingMinimal', 'thinkingLow', 'thinkingMedium',
  'thinkingHigh', 'thinkingXhigh', 'bashMode',
]
const optionalColors = ['scrollbarTrack', 'scrollbarThumb', 'searchMatchBg', 'searchMatchText', 'thinkingMax']

/** @param {string} name */
async function render(name) {
  const scheme = await load_theme_scheme(reporter, name)
  assert.ok(pi && scheme)
  const template = await fs.readFile(resolve_app_template_filepath(pi, scheme), 'utf8')
  return { scheme, content: await pi.render(pi, template, scheme) }
}

describe('pi theme', () => {
  it('renders every scheme as a complete theme named after the scheme', async () => {
    for (const name of XDG_CONFIG_NODE_ASSET_THEMES) {
      const { scheme, content } = await render(name)
      const theme = JSON.parse(content)
      assert.equal(theme.name, name)
      assert.equal(theme.appearance, scheme.darken ? 'dark' : 'light', name)
      assert.deepEqual(Object.keys(theme).filter(field => !fields.includes(field)), [], name)

      const tokens = Object.keys(theme.colors)
      assert.deepEqual(requiredColors.filter(token => !tokens.includes(token)), [], name)
      assert.deepEqual(
        tokens.filter(token => !requiredColors.includes(token) && !optionalColors.includes(token)),
        [],
        name,
      )
      for (const [token, value] of Object.entries(theme.colors)) {
        // "" keeps the terminal default; everything else is a concrete RGB color.
        assert.match(value, /^(?:#[\da-f]{6})?$/i, `${name}: ${token}`)
      }
    }
  })

  it('rejects rendered themes whose identity does not match the scheme', async () => {
    const { scheme } = await render('rosepine-main')
    assert.ok(pi)
    await assert.rejects(
      pi.render(pi, '{"name":"rosepine-moon","appearance":"dark","colors":{}}', scheme),
      /Invalid pi theme identity: rosepine-main/,
    )
  })

  it('publishes the selected theme as "local" without duplicating a generated name', async t => {
    const home = await fs.mkdtemp(path.join(os.tmpdir(), 'pi-theme-test-'))
    t.after(() => fs.rm(home, { recursive: true, force: true }))
    assert.ok(pi)
    const app = { ...pi, home, active: () => true }
    assert.ok(app.apply)
    await gen_themes_per_app(reporter, app)
    const { scheme, content } = await render('catppuccin-mocha')
    await app.apply(/** @type {never} */ (app), content, scheme, reporter)

    const directory = path.join(home, 'themes')
    const files = (await fs.readdir(directory)).sort()
    assert.deepEqual(files, [...XDG_CONFIG_NODE_ASSET_THEMES.map(name => `${name}.json`), 'local.json'].sort())
    // Pi requires each theme name to match its file stem and be unique.
    for (const file of files) {
      const theme = JSON.parse(await fs.readFile(path.join(directory, file), 'utf8'))
      assert.equal(theme.name, path.basename(file, '.json'))
    }
    assert.deepEqual(
      JSON.parse(await fs.readFile(path.join(directory, 'local.json'), 'utf8')),
      { ...JSON.parse(content), name: 'local' },
    )
  })
})
