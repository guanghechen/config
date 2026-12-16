import assert from 'node:assert/strict'
import fs from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { describe, it } from 'node:test'

import { handleSyncConfigWindowsTerminal } from './sync-config-windows-terminal.mjs'

describe('sync-config-windows-terminal', () => {
  it('leaves the theme-owned bell style alone and keeps WSL titles visible', async t => {
    const directory = await fs.mkdtemp(path.join(os.tmpdir(), 'sync-config-windows-terminal-'))
    t.after(() => fs.rm(directory, { recursive: true, force: true }))
    const target = path.join(directory, 'settings.json')
    await fs.writeFile(target, JSON.stringify({
      profiles: {
        defaults: { bellStyle: ['audible'], suppressApplicationTitle: true },
        list: [
          { source: 'Microsoft.WSL', suppressApplicationTitle: true },
          { source: 'Windows.Terminal.PowershellCore', suppressApplicationTitle: true },
        ],
      },
    }))

    handleSyncConfigWindowsTerminal(target)

    const settings = JSON.parse(await fs.readFile(target, 'utf8'))
    assert.deepEqual(settings.profiles.defaults.bellStyle, ['audible'])
    assert.equal(settings.profiles.defaults.suppressApplicationTitle, false)
    assert.equal(settings.profiles.list[0].suppressApplicationTitle, false)
    assert.equal(settings.profiles.list[1].suppressApplicationTitle, true)
  })
})
