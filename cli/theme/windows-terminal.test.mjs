import assert from 'node:assert/strict'
import fs from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { describe, it } from 'node:test'

import definition from '../../asset/theme/template/windows-terminal/meta.mjs'
import { load_theme_scheme, resolve_app_template_filepath } from './util.mjs'

const reporter = { error(/** @type {unknown} */ message) { throw new Error(String(message)) } }

describe('Windows Terminal theme', () => {
  it('rings the bell as a taskbar flash and keeps unrelated settings', async t => {
    const home = await fs.mkdtemp(path.join(os.tmpdir(), 'windows-terminal-theme-'))
    t.after(() => fs.rm(home, { recursive: true, force: true }))
    const local = path.join(home, 'settings.json')
    await fs.writeFile(local, JSON.stringify({
      copyOnSelect: true,
      profiles: { defaults: { bellStyle: ['window'] }, list: [{ name: 'Ubuntu' }] },
    }))
    const scheme = await load_theme_scheme(reporter, 'vsc-dark-modern')
    assert.ok(scheme)
    const app = { name: 'windows-terminal', home, local }
    const template = await fs.readFile(resolve_app_template_filepath(app, scheme), 'utf8')
    const render = /** @type {NonNullable<typeof definition.on_render>} */ (definition.on_render)

    const settings = JSON.parse(await render(/** @type {never} */ (app), template, scheme))

    assert.deepEqual(settings.profiles.defaults.bellStyle, ['taskbar'])
    assert.equal(settings.copyOnSelect, true)
    assert.deepEqual(settings.profiles.list, [{ name: 'Ubuntu' }])
  })
})
