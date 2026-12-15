import path from 'node:path'

import {
  applyGhosttyThemeAppearance,
  validateGhosttyThemeAppearance,
} from './shader.mjs'
import { reload_app } from '#cli/theme/util'
import { PLATFORM, XDG_CONFIG_HOME } from '#env'
import { command_exists, signal_process } from '#util/command'

/** @type {import('../../../../cli/theme/types.d.ts').IThemeAppMeta} */
export default {
  location: path.join(XDG_CONFIG_HOME, 'ghostty'),
  active: { directory: '.' },
  themes: 'theme/',
  extname: '',
  local: 'local/theme.conf',
  on_prepare: async function (app, _content, scheme) {
    await validateGhosttyThemeAppearance({
      home: app.home,
      appearance: scheme.darken ? 'dark' : 'light',
    })
  },
  on_apply: async function (app, content, scheme) {
    await applyGhosttyThemeAppearance({
      home: app.home,
      appearance: scheme.darken ? 'dark' : 'light',
      themeContent: content,
    })
  },
  on_after_apply: async function (app, _scheme, reporter) {
    if (PLATFORM === 'win') return
    if (!await command_exists(reporter, 'ghostty')) return
    await reload_app(app, () => signal_process(reporter, 'SIGUSR2', 'ghostty'))
  },
}
