import assert from 'node:assert/strict'
import fs from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { describe, it } from 'node:test'

import definition from '../../asset/theme/template/bat/meta.mjs'

const hookReporter = { debug() {}, info() {}, warn() {}, error() {} }

// The hook reads only `home` and the scheme identity, so tests pass partial fixtures.
/** @param {object} app @param {object} themeScheme */
function afterApply(app, themeScheme) {
  const hook = /** @type {NonNullable<typeof definition.on_after_apply>} */ (definition.on_after_apply)
  return hook(/** @type {never} */ (app), /** @type {never} */ (themeScheme), hookReporter)
}

/** @param {import('node:test').TestContext} t */
async function createFixture(t) {
  const home = await fs.realpath(await fs.mkdtemp(path.join(os.tmpdir(), 'bat-config-')))
  t.after(() => fs.rm(home, { recursive: true, force: true }))
  return { app: { home }, config: path.join(home, 'config') }
}

describe('Bat config updates', () => {
  it('creates the managed options when the config is missing', async t => {
    const { app, config } = await createFixture(t)
    await afterApply(app, { theme: 'rosepine', variant: 'main' })
    assert.equal(await fs.readFile(config, 'utf8'), '--theme=rosepine-main\n--italic-text=always\n')
  })

  it('replaces managed options and preserves personal options', async t => {
    const { app, config } = await createFixture(t)
    await fs.writeFile(config, '# personal\n--style=numbers\n--theme gruvbox-dark\n--italic-text=never\n--map-syntax=*.conf:INI\n\n')
    await afterApply(app, { theme: 'vsc', variant: 'dark-modern' })
    const expected = '--theme=vsc-dark-modern\n--italic-text=always\n# personal\n--style=numbers\n--map-syntax=*.conf:INI\n'
    assert.equal(await fs.readFile(config, 'utf8'), expected)

    await afterApply(app, { theme: 'vsc', variant: 'dark-modern' })
    assert.equal(await fs.readFile(config, 'utf8'), expected)
  })

  it('keeps related options that only share the managed prefix', async t => {
    const { app, config } = await createFixture(t)
    await fs.writeFile(config, '--theme=old\n--theme-dark=gruvbox-dark\n')
    await afterApply(app, { theme: 'kanagawa', variant: 'wave' })
    assert.equal(
      await fs.readFile(config, 'utf8'),
      '--theme=kanagawa-wave\n--italic-text=always\n--theme-dark=gruvbox-dark\n',
    )
  })
})
