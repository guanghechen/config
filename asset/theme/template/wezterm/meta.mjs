import path from 'node:path'

import { write_file_atomic } from '#cli/theme/util'
import { XDG_CONFIG_HOME, XDG_CONFIG_NODE_ASSET_WALLPAPER_DIR } from '#env'

/** @type {import('../../../../cli/theme/types.d.ts').IThemeAppMeta} */
export default {
  location: path.join(XDG_CONFIG_HOME, 'wezterm'),
  active: { directory: '.' },
  themes: 'theme/',
  extname: '.lua',
  local: 'local/theme.lua',
  // Background settings join the selected theme only, in the same single write.
  on_apply: async function (app, content, scheme) {
    const backgroundImagePath = scheme.darken
      ? path.join(XDG_CONFIG_NODE_ASSET_WALLPAPER_DIR, 'Flowerlit-Prayers.jpg')
      : path.join(XDG_CONFIG_NODE_ASSET_WALLPAPER_DIR, 'Barrett-Girl.jpg')

    const backgroundConfig = `
        config.background = {
          {
            source = { Color = "${scheme.palette.unified.bg0}" },
            height = "100%",
            width = "100%",
          },
          -- {
          --   source = { File = '${backgroundImagePath}' },
          --   attachment = "Fixed",
          --   height = "Contain",
          --   width = "100%",
          --   opacity = 0.9,
          --   repeat_x = "Mirror",
          --   repeat_y = "NoRepeat",
          --   horizontal_align = "Right",
          --   vertical_align = "Middle",
          -- },
          {
            source = { Color = "${scheme.palette.unified.bg0}" },
            height = "100%",
            width = "100%",
            opacity = 0.9,
          },
        }
      end`
      .split(/\n/g)
      .map(line => line.replace(/^[ ]{6}/, ''))
      .join('\n')

    await write_file_atomic(
      path.join(app.home, app.local),
      content
        .replace(/^end$/m, backgroundConfig)
        .replace('@class theme.vsc_dark_modern', '@class theme.local'),
    )
  },
}
