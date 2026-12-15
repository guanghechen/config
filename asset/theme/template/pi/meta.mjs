import path from 'node:path'

import { XDG_CONFIG_HOME } from '#env'
import { gen_full_theme_name, render_template, write_file_atomic } from '#cli/theme/util'

// Pi rejects duplicate theme names, so the selected copy must not reuse the scheme name.
const local_theme_name = 'local'

/** @type {import('../../../../cli/theme/types.d.ts').IThemeAppMeta} */
export default {
  location: path.join(XDG_CONFIG_HOME, 'pi'),
  active: { directory: '.' },
  themes: 'themes/',
  extname: '.json',
  local: 'themes/local.json',
  on_render: async function (_app, template, scheme) {
    const content = await render_template(template, scheme)
    const theme = JSON.parse(content)
    const name = gen_full_theme_name(scheme.theme, scheme.variant)
    if (theme.name !== name || theme.appearance !== (scheme.darken ? 'dark' : 'light')) {
      throw new Error(`Invalid pi theme identity: ${name}`)
    }
    return JSON.stringify(theme, null, 2) + '\n'
  },
  on_apply: async function (app, content) {
    const theme = { ...JSON.parse(content), name: local_theme_name }
    // Pi hot-reloads the selected file; publish it with one rename.
    await write_file_atomic(path.join(app.home, app.local), JSON.stringify(theme, null, 2) + '\n')
  },
}
