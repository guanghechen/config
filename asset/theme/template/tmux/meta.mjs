import path from 'node:path'

import { reload_app } from '#cli/theme/util'
import { XDG_CONFIG_HOME } from '#env'
import { exec } from '#util/command'

/** @type {import('../../../../cli/theme/types.d.ts').IThemeAppMeta} */
export default {
  location: path.join(XDG_CONFIG_HOME, 'tmux'),
  active: { directory: '.' },
  themes: 'theme/scheme/',
  extname: '.tmux.conf',
  local: 'local/theme.tmux.conf',
  on_after_apply: async function (app, _scheme, reporter) {
    if (!process.env.TMUX) return

    const script_filepath = path.join(app.home, 'script/load-theme.sh')
    await reload_app(app, () => exec({ reporter, cmd: '/bin/bash', args: [script_filepath], silent: true }))
  },
}
