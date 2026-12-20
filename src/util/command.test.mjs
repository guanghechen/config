import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import { Reporter } from '#stl/reporter'
import { exec } from '#util/command'

describe('exec', () => {
  it('decodes a character whose bytes arrive in two chunks', async () => {
    // "中" is E4 B8 AD in UTF-8; the pause makes the first byte arrive on its own.
    const script = 'process.stdout.write(Buffer.from([0xe4])); setTimeout(() => process.stdout.write(Buffer.from([0xb8, 0xad])), 50)'
    const { stdout } = await exec({
      reporter: new Reporter({ output: () => {} }),
      cmd: process.execPath,
      args: ['-e', script],
      silent: true,
    })

    assert.equal(stdout, '中')
  })
})
