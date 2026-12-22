import path from 'node:path'

import { reload_app } from '#cli/theme/util'
import { PLATFORM, XDG_CONFIG_HOME } from '#env'
import { signal_process } from '#util/command'

/** @type {import('../../../../cli/theme/types.d.ts').IThemeAppMeta} */
export default {
  location: path.join(XDG_CONFIG_HOME, 'yui'),
  active: { directory: '.' },
  themes: 'conf/tui/themes/',
  extname: '.toml',
  local: 'conf/tui/themes/local.toml',
  on_after_apply: async function (app, _scheme, reporter) {
    if (PLATFORM === 'win') return
    const process_name =
      PLATFORM === 'nix' || PLATFORM === 'wsl' ? 'yui-tui' : 'yui'
    await reload_app(app, () => signal_process(reporter, 'SIGUSR2', process_name))
  },
}
