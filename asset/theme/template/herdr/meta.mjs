import path from 'node:path'

import { reload_app } from '#cli/theme/util'
import { XDG_CONFIG_HOME } from '#env'
import { command_exists, exec } from '#util/command'

/** @type {import('../../../../cli/theme/types.d.ts').IThemeAppMeta} */
export default {
  location: path.join(XDG_CONFIG_HOME, 'herdr'),
  active: {
    all: [
      { file: 'config.shared.toml' },
      { file: 'script/sync.mjs' },
    ],
  },
  themes: 'theme/',
  extname: '.json',
  local: 'theme/local.json',
  on_after_apply: async function (app, _scheme, reporter) {
    // Syncing writes the theme into herdr's config, so a failure here fails the apply.
    await exec({
      reporter,
      cmd: process.execPath,
      args: [path.join(app.home, 'script', 'sync.mjs')],
    })

    if (!await command_exists(reporter, 'herdr')) return
    await reload_app(app, async () => {
      const { stdout } = await exec({
        reporter,
        cmd: 'herdr',
        args: ['status', 'server', '--json'],
        silent: true,
      })
      if (!JSON.parse(stdout).running) return

      await exec({ reporter, cmd: 'herdr', args: ['server', 'reload-config'], silent: true })
    })
  },
}
