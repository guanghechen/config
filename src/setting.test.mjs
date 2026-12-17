import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import fs from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { describe, it } from 'node:test'

import { Setting } from './setting.mjs'

const reporter = { debug() {}, info() {}, warn() {}, error() {} }

/** @param {import('node:test').TestContext} t */
async function createSetting(t) {
  const directory = await fs.mkdtemp(path.join(os.tmpdir(), 'setting-'))
  t.after(() => fs.rm(directory, { recursive: true, force: true }))
  const bashPath = path.join(directory, 'setting.local.bash')
  const ps1Path = path.join(directory, 'setting.local.ps1')
  return { bashPath, ps1Path, setting: new Setting({ reporter, bashPath, ps1Path }) }
}

describe('Setting', () => {
  it('reads back a numeric-looking Python environment name as written', async t => {
    const { bashPath, ps1Path, setting } = await createSetting(t)

    await setting.save({ app_python_env: '3.11' })

    assert.equal((await setting.load()).app_python_env, '3.11')
    assert.match(await fs.readFile(bashPath, 'utf8'), /^export GHC_APP_PYTHON_ENV="3\.11"$/m)
    assert.match(await fs.readFile(ps1Path, 'utf8'), /^\$env:GHC_APP_PYTHON_ENV = '3\.11'$/m)
  })

  it('writes a file that bash sources to the same values', { skip: process.platform === 'win32' }, async t => {
    const { bashPath, setting } = await createSetting(t)
    await setting.save({ app_python_env: '3.11', theme: 'rosepine-dawn' })

    const result = spawnSync(
      'bash',
      ['--noprofile', '--norc', '-c', 'source "$1"; printf "%s|%s" "$GHC_APP_PYTHON_ENV" "$GHC_THEME"', 'bash', bashPath],
      { encoding: 'utf8' },
    )

    assert.equal(result.stdout, '3.11|rosepine-dawn')
  })

  it('rejects values that are unknown or not plain tokens without writing', async t => {
    const { bashPath, setting } = await createSetting(t)

    await assert.rejects(setting.save({ theme: 'x;uname' }), /Invalid setting theme: "x;uname"/)
    await assert.rejects(setting.save({ app_python_env: 'a b' }), /Invalid setting app_python_env/)
    // conda would read these names as an option or a path
    await assert.rejects(setting.save({ app_python_env: '-n' }), /Invalid setting app_python_env/)
    await assert.rejects(setting.save({ app_python_env: '..' }), /Invalid setting app_python_env/)
    await assert.rejects(setting.save({ app_edition_node: Number.NaN }), /Invalid setting app_edition_node: NaN/)
    await assert.rejects(setting.save(/** @type {never} */ ({ toString: 'x' })), /Invalid setting toString/)
    await assert.rejects(fs.access(bashPath))
    assert.equal(await setting.set('theme', 'not-a-scheme'), false)
    assert.equal(await setting.set(/** @type {never} */ ('constructor'), /** @type {never} */ ('x')), false)
  })

  it('keeps unrelated settings when saving one value', async t => {
    const { setting } = await createSetting(t)

    await setting.save({ app_python_env: 'lemon-311' })
    await setting.save({ theme: 'rosepine-dawn' })

    const data = await setting.load()
    assert.equal(data.app_python_env, 'lemon-311')
    assert.equal(data.theme, 'rosepine-dawn')
  })

  it('falls back to defaults with a warning for invalid values in the local file', async t => {
    const { bashPath, ps1Path } = await createSetting(t)
    await fs.writeFile(bashPath, 'export GHC_THEME=not-a-scheme\nexport GHC_APP_EDITION_NODE=22\n')
    /** @type {unknown[][]} */
    const warnings = []
    const setting = new Setting({ reporter: { ...reporter, warn: (...args) => warnings.push(args) }, bashPath, ps1Path })

    const data = await setting.load()

    assert.equal(data.theme, 'vsc-dark-modern')
    assert.equal(data.app_edition_node, 22)
    assert.deepEqual(warnings, [[`Ignoring invalid theme in ${bashPath}:`, 'not-a-scheme']])
  })
})
