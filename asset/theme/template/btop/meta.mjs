import path from 'node:path'

import { reload_app } from '#cli/theme/util'
import { PLATFORM, XDG_CONFIG_HOME } from '#env'
import { command_exists, signal_process } from '#util/command'

/** @type {import('../../../../cli/theme/types.d.ts').IThemeAppMeta} */
export default {
  location: path.join(XDG_CONFIG_HOME, 'btop'),
  active: { directory: '.' },
  themes: 'themes/',
  extname: '.theme',
  local: 'themes/local.theme',
  on_after_apply: async function (app, _scheme, reporter) {
    if (PLATFORM === 'win') return
    if (!await command_exists(reporter, 'btop')) return
    await reload_app(app, () => signal_process(reporter, 'SIGUSR2', 'btop'))
  },
}
