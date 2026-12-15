import fs from 'node:fs/promises'
import path from 'node:path'

import { write_file_atomic } from '#cli/theme/util'
import { XDG_CONFIG_HOME, XDG_CONFIG_NODE_ASSET_WALLPAPER_DIR } from '#env'

const backgroundImagePaths = {
  dark: path.join(XDG_CONFIG_NODE_ASSET_WALLPAPER_DIR, 'Flowerlit-Prayers.png'),
  light: path.join(XDG_CONFIG_NODE_ASSET_WALLPAPER_DIR, 'Barrett-Girl.png'),
}

/** @type {import('../../../../cli/theme/types.d.ts').IThemeAppMeta} */
export default {
  location: path.join(XDG_CONFIG_HOME, 'kitty'),
  active: { directory: '.' },
  themes: 'theme/',
  extname: '.conf',
  local: 'local/theme.conf',
  on_prepare: async function (_app, _content, scheme) {
    const backgroundImagePath = backgroundImagePaths[scheme.darken ? 'dark' : 'light']
    const stat = await fs.stat(backgroundImagePath)
    if (!stat.isFile()) {
      throw new Error('Kitty wallpaper is not a file: ' + backgroundImagePath)
    }
  },
  // The wallpaper path is machine-specific, so it joins the selected theme only.
  on_apply: async function (app, content, scheme) {
    const backgroundImagePath = backgroundImagePaths[scheme.darken ? 'dark' : 'light']
    await write_file_atomic(
      path.join(app.home, app.local),
      `${content}\n\nbackground_image ${backgroundImagePath}\n`,
    )
  },
}
