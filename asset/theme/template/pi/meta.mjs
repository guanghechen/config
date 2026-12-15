import fs from 'node:fs/promises'
import path from 'node:path'

import { XDG_CONFIG_HOME } from '#env'
import { gen_full_theme_name, render_template } from '#cli/theme/util'

// Pi rejects duplicate theme names, so the selected copy must not reuse the scheme name.
const local_theme_name = 'local'

export default {
  location: path.join(XDG_CONFIG_HOME, 'pi'),
  active: { directory: '.' },
  themes: 'themes/',
  extname: '.json',
  local: 'themes/local.json',
  on_render: async function (_app, template, scheme) {
    const content = await render_template(template, scheme)
    if (content.includes('{{')) throw new Error('Unresolved expression in pi theme')
    const theme = JSON.parse(content)
    const name = gen_full_theme_name(scheme.theme, scheme.variant)
    if (theme.name !== name || theme.appearance !== (scheme.darken ? 'dark' : 'light')) {
      throw new Error(`Invalid pi theme identity: ${name}`)
    }
    return JSON.stringify(theme, null, 2) + '\n'
  },
  on_apply: async function (app, content) {
    const theme = { ...JSON.parse(content), name: local_theme_name }
    const directory = path.join(app.home, app.themes)
    await fs.mkdir(directory, { recursive: true })
    // Pi hot-reloads the selected file; publish it with one rename.
    const temporary = await fs.mkdtemp(path.join(directory, '.pi-theme-'))
    try {
      const staged = path.join(temporary, 'theme.json')
      await fs.writeFile(staged, JSON.stringify(theme, null, 2) + '\n', { mode: 0o644 })
      await fs.rename(staged, path.join(app.home, app.local))
    } finally {
      await fs.rm(temporary, { recursive: true, force: true })
    }
  },
}
