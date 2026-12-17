import assert from 'node:assert/strict'
import fs from 'node:fs'
import fsPromises from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { describe, it } from 'node:test'

import { XDG_CONFIG_NODE_ASSET_THEMES } from '#env'
import { exec } from '#util/command'

import { applyThemeToApps, genThemesForApps, resolveThemeToggle } from './theme.mjs'
import { apps } from './theme/config.mjs'
import {
  ThemeReloadError,
  gen_themes_per_app,
  load_theme_scheme,
  prepare_theme_per_app,
  reload_app,
  render_template,
  resolve_app_template_filepath,
  write_file_atomic,
} from './theme/util.mjs'

function createReporter() {
  /** @type {unknown[][]} */
  const errors = []
  /** @type {unknown[][]} */
  const warnings = []
  return {
    errors,
    warnings,
    reporter: {
      debug() {},
      info() {},
      /** @param {...unknown} args */
      warn(...args) {
        warnings.push(args)
      },
      /** @param {...unknown} args */
      error(...args) {
        errors.push(args)
      },
    },
  }
}

function createSchemeLoader() {
  /** @type {Record<string, { theme: string, variant: string, opposite: string, darken: boolean }>} */
  const schemes = {
    'catppuccin-latte': {
      theme: 'catppuccin',
      variant: 'latte',
      opposite: 'frappe',
      darken: false,
    },
    'catppuccin-frappe': {
      theme: 'catppuccin',
      variant: 'frappe',
      opposite: 'mocha',
      darken: true,
    },
    'catppuccin-mocha': {
      theme: 'catppuccin',
      variant: 'mocha',
      opposite: 'macchiato',
      darken: true,
    },
    'catppuccin-macchiato': {
      theme: 'catppuccin',
      variant: 'macchiato',
      opposite: 'latte',
      darken: true,
    },
    standalone: {
      theme: 'standalone',
      variant: '',
      opposite: '',
      darken: true,
    },
  }
  /**
   * @param {{ error: (...args: unknown[]) => void }} reporter
   * @param {string} theme
   */
  return async (reporter, theme) => {
    const scheme = schemes[theme]
    if (!scheme) reporter.error('Unknown theme:', theme)
    // Toggle resolution reads only identity fields, so these fixtures omit palettes.
    return /** @type {never} */ (scheme)
  }
}

describe('theme toggle resolution', () => {
  it('follows exactly one opposite transition', async () => {
    const { reporter } = createReporter()
    const result = await resolveThemeToggle(
      reporter,
      'catppuccin-frappe',
      createSchemeLoader(),
    )

    assert.equal(result.ok && result.theme, 'catppuccin-mocha')
  })

  it('uses the explicitly supplied theme as the transition source', async () => {
    const { reporter } = createReporter()
    const result = await resolveThemeToggle(
      reporter,
      'catppuccin-latte',
      createSchemeLoader(),
    )

    assert.equal(result.ok && result.theme, 'catppuccin-frappe')
  })

  it('keeps themes that do not declare an opposite', async () => {
    const { reporter } = createReporter()
    const result = await resolveThemeToggle(
      reporter,
      'standalone',
      createSchemeLoader(),
    )

    assert.equal(result.ok && result.theme, 'standalone')
  })

  it('returns an explicit failure when the source theme cannot be loaded', async () => {
    const { reporter, errors } = createReporter()
    const result = await resolveThemeToggle(
      reporter,
      'missing',
      createSchemeLoader(),
    )

    assert.equal(result.ok, false)
    assert.equal(errors.length, 1)
  })
})

describe('rosepine theme schemes', () => {
  /**
   * @param {string} foreground
   * @param {string} background
   */
  function contrast(foreground, background) {
    /** @param {string} color */
    const luminance = color => {
      const channels = /** @type {RegExpMatchArray} */ (color.slice(1).match(/../g)).map(hex => {
        const value = Number.parseInt(hex, 16) / 255
        return value <= 0.04045 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4
      })
      return channels[0] * 0.2126 + channels[1] * 0.7152 + channels[2] * 0.0722
    }
    const values = [luminance(foreground), luminance(background)]
    return (Math.max(...values) + 0.05) / (Math.min(...values) + 0.05)
  }

  for (const variant of ['main', 'moon', 'dawn']) {
    it(`keeps foregrounds and selections readable for rosepine-${variant}`, async () => {
      const { errors, reporter } = createReporter()
      const scheme = await load_theme_scheme(reporter, `rosepine-${variant}`)

      assert.equal(errors.length, 0)
      assert.ok(scheme)
      assert.ok(scheme.palette.rosepine)
      const { rosepine, unified } = scheme.palette
      assert.deepEqual(
        [unified.bg0, unified.bg1, unified.bg2, unified.bg3, unified.bg4],
        [
          rosepine.base,
          rosepine.surface,
          rosepine.overlay,
          rosepine.highlightMed,
          rosepine.highlightHigh,
        ],
      )

      const foregrounds = Object.entries(unified).filter(([key]) =>
        ['fg1', 'fg2', 'grey', 'red', 'green', 'yellow', 'blue', 'purple', 'aqua', 'orange'].includes(key) ||
        key.startsWith('token') || key.startsWith('bright'),
      )
      for (const [role, color] of foregrounds) {
        for (const background of [unified.bg0, unified.bg1, unified.bg2]) {
          const minimum = variant === 'dawn' ? 6 : 4.5
          assert.ok(contrast(color, background) >= minimum, `${variant}/${role} on ${background}`)
        }
      }
      if (variant === 'dawn') {
        assert.ok(contrast(unified.fg1, unified.bg0) >= 12)
        for (const color of [unified.fg3, unified.fg4]) {
          assert.ok(contrast(color, unified.bg2) >= 4.5)
        }
      }
      for (const background of [
        unified.bg3,
        unified.diffAdd,
        unified.diffAddInline,
        unified.diffDel,
        unified.diffDelInline,
      ]) {
        assert.ok(contrast(unified.fg1, background) >= 4.5, `${variant}/text on ${background}`)
      }
      assert.ok(contrast(unified.green, unified.diffAdd) >= 4.5)
      assert.ok(contrast(unified.red, unified.diffDel) >= 4.5)
      assert.ok(contrast(unified.diffAdd, unified.diffAddInline) >= 1.15)
      assert.ok(contrast(unified.diffDel, unified.diffDelInline) >= 1.15)
      assert.notEqual(unified.tokenNumber, unified.tokenString)
    })
  }
})

describe('vsc theme schemes', () => {
  const variants = [
    [
      'vsc-dark-modern',
      '#264F78',
      ['#AEAFAD', '#E3E4E229', '#9CCC2C33', '#FF000033'],
      [
        '#000000', '#CD3131', '#0DBC79', '#DCDCAA',
        '#2472C8', '#BC3FBC', '#11A8CD', '#E5E5E5',
        '#666666', '#F14C4C', '#23D18B', '#F5F543',
        '#3B8EEA', '#D670D6', '#29B8DB', '#E5E5E5',
      ],
    ],
    [
      'vsc-light-modern',
      '#ADD6FF',
      ['#000000', '#33333333', '#9CCC2C40', '#FF000033'],
      [
        '#000000', '#CD3131', '#107C10', '#795E26',
        '#0451A5', '#BC05BC', '#0598BC', '#555555',
        '#666666', '#CD3131', '#14CE14', '#B5BA00',
        '#0451A5', '#BC05BC', '#0598BC', '#A5A5A5',
      ],
    ],
  ]

  for (const [name, selection, editor, ansi] of variants) {
    it(`follows the upstream editor and terminal roles for ${name}`, async () => {
      const { errors, reporter } = createReporter()
      const scheme = await load_theme_scheme(reporter, /** @type {string} */ (name))

      assert.equal(errors.length, 0)
      assert.ok(scheme)
      const { unified, vsc } = scheme.palette
      assert.ok(vsc)
      assert.equal(vsc.editor_selectionBackground, selection)
      assert.deepEqual(
        [
          vsc.editorCursor_foreground,
          vsc.editorWhitespace_foreground,
          vsc.diffEditor_insertedTextBackground,
          vsc.diffEditor_removedTextBackground,
        ],
        editor,
      )
      assert.deepEqual(
        [unified.diffDel, unified.diffDelInline, unified.diffAdd, unified.diffAddInline],
        [vsc.diffDel, vsc.diffDelInline, vsc.diffAdd, vsc.diffAddInline],
      )
      assert.deepEqual(
        [
          vsc.terminal_ansiBlack,
          vsc.terminal_ansiRed,
          vsc.terminal_ansiGreen,
          vsc.terminal_ansiYellow,
          vsc.terminal_ansiBlue,
          vsc.terminal_ansiMagenta,
          vsc.terminal_ansiCyan,
          vsc.terminal_ansiWhite,
          vsc.terminal_ansiBrightBlack,
          vsc.terminal_ansiBrightRed,
          vsc.terminal_ansiBrightGreen,
          vsc.terminal_ansiBrightYellow,
          vsc.terminal_ansiBrightBlue,
          vsc.terminal_ansiBrightMagenta,
          vsc.terminal_ansiBrightCyan,
          vsc.terminal_ansiBrightWhite,
        ],
        ansi,
      )
    })
  }
})

describe('kanagawa theme schemes', () => {
  const variants = [
    ['kanagawa-wave', true, 'lotus', '#1F1F28'],
    ['kanagawa-dragon', true, '', '#181616'],
    ['kanagawa-lotus', false, 'wave', '#F2ECBC'],
  ]

  for (const [name, darken, opposite, background] of variants) {
    it(`loads and renders ${name}`, async () => {
      const { errors, reporter } = createReporter()
      const scheme = await load_theme_scheme(reporter, /** @type {string} */ (name))

      assert.equal(errors.length, 0)
      assert.ok(scheme)
      assert.equal(scheme.theme, 'kanagawa')
      assert.equal(scheme.darken, darken)
      assert.equal(scheme.opposite, opposite)
      assert.equal(
        await render_template('{{kanagawa.crystalBlue}} {{unified.bg0}}', scheme),
        `#7E9CD8 ${background}`,
      )
    })
  }

  it('toggles wave to lotus through the real scheme files', async () => {
    const { errors, reporter } = createReporter()
    const result = await resolveThemeToggle(reporter, 'kanagawa-wave')

    assert.equal(errors.length, 0)
    assert.equal(result.ok && result.theme, 'kanagawa-lotus')
  })
})

describe('theme app template resolution', () => {
  it('prefers an exact theme-family template', () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'theme-template-'))
    const appDir = path.join(root, 'tmux')

    try {
      fs.mkdirSync(appDir, { recursive: true })
      fs.writeFileSync(path.join(appDir, 'default.hbs'), 'default\n')
      fs.writeFileSync(path.join(appDir, 'kanagawa.hbs'), 'kanagawa\n')

      assert.equal(
        resolve_app_template_filepath(
          /** @type {never} */ ({ name: 'tmux' }),
          /** @type {never} */ ({ theme: 'kanagawa' }),
          root,
        ),
        path.join(appDir, 'kanagawa.hbs'),
      )
    } finally {
      fs.rmSync(root, { recursive: true, force: true })
    }
  })

  it('falls back to the app default template', () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'theme-template-'))
    const appDir = path.join(root, 'tmux')

    try {
      fs.mkdirSync(appDir, { recursive: true })
      fs.writeFileSync(path.join(appDir, 'default.hbs'), 'default\n')

      assert.equal(
        resolve_app_template_filepath(
          /** @type {never} */ ({ name: 'tmux' }),
          /** @type {never} */ ({ theme: 'kanagawa' }),
          root,
        ),
        path.join(appDir, 'default.hbs'),
      )
    } finally {
      fs.rmSync(root, { recursive: true, force: true })
    }
  })

  it('reports missing templates with both attempted paths', () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'theme-template-'))

    try {
      assert.throws(
        () => resolve_app_template_filepath(
          /** @type {never} */ ({ name: 'tmux' }),
          /** @type {never} */ ({ theme: 'kanagawa' }),
          root,
        ),
        error => {
          assert.ok(error instanceof Error)
          assert.match(error.message, /tmux/)
          assert.match(error.message, /kanagawa\.hbs/)
          assert.match(error.message, /default\.hbs/)
          return true
        },
      )
    } finally {
      fs.rmSync(root, { recursive: true, force: true })
    }
  })

  it('rejects unsafe app and family path segments', () => {
    assert.throws(
      () => resolve_app_template_filepath(
        /** @type {never} */ ({ name: '../tmux' }),
        /** @type {never} */ ({ theme: 'kanagawa' }),
      ),
      /Invalid app template path segment/,
    )
    assert.throws(
      () => resolve_app_template_filepath(
        /** @type {never} */ ({ name: 'tmux' }),
        /** @type {never} */ ({ theme: '../kanagawa' }),
      ),
      /Invalid theme family template path segment/,
    )
  })

  it('provides a default template for every configured app', () => {
    for (const app of apps) {
      assert.equal(
        resolve_app_template_filepath(
          app,
          /** @type {never} */ ({ theme: 'missing-family' }),
        ),
        path.resolve('asset/theme/template', app.name, 'default.hbs'),
      )
    }
  })

  it('provides resolved VSC templates for every non-Neovim app', async () => {
    const { errors, reporter } = createReporter()
    const schemes = await Promise.all([
      load_theme_scheme(reporter, 'vsc-dark-modern'),
      load_theme_scheme(reporter, 'vsc-light-modern'),
    ])
    assert.equal(errors.length, 0)

    for (const app of apps.filter(app => !['nvim', 'nvim-nvchad', 'nvim-stable'].includes(app.name))) {
      const templatePath = resolve_app_template_filepath(
        app,
        /** @type {never} */ ({ theme: 'vsc' }),
      )
      assert.equal(
        templatePath,
        path.resolve('asset/theme/template', app.name, 'vsc.hbs'),
      )

      const template = fs.readFileSync(templatePath, 'utf8')
      for (const scheme of schemes) {
        assert.ok(scheme)
        const content = await render_template(template, scheme)
        assert.doesNotMatch(content, /\{\{[^\n]+\}\}/, `${app.name}/${scheme.variant}`)
      }
    }
  })

  it('keeps the Codex VSC theme equal to Bat plus explicit Codex extensions', () => {
    const templateRoot = path.resolve('asset/theme/template')
    const bat = fs.readFileSync(path.join(templateRoot, 'bat/vsc.hbs'), 'utf8')
    const codex = fs.readFileSync(path.join(templateRoot, 'codex/vsc.hbs'), 'utf8')
    const extensionPattern =
      /      <!-- BEGIN Codex extensions:[\s\S]*?      <!-- END Codex extensions\. -->\n/
    const extension = codex.match(extensionPattern)?.[0]

    assert.ok(extension)
    assert.match(extension, /markup\.inserted, markup\.inserted\.diff, diff\.inserted/)
    assert.match(extension, /markup\.deleted, markup\.deleted\.diff, diff\.deleted/)
    assert.match(extension, /entity\.name\.section/)
    assert.equal(codex.replace(extensionPattern, ''), bat)
  })

  it('composites Codex VSC diff backgrounds for its RGB-only renderer', async () => {
    const template = fs.readFileSync(
      path.resolve('asset/theme/template/codex/vsc.hbs'),
      'utf8',
    )
    const cases = [
      ['vsc-dark-modern', '#384222', '#4C1919'],
      ['vsc-light-modern', '#E6F2CA', '#FFCCCC'],
    ]

    for (const [name, inserted, deleted] of cases) {
      const { errors, reporter } = createReporter()
      const scheme = await load_theme_scheme(reporter, name)
      assert.equal(errors.length, 0)
      assert.ok(scheme)

      const content = await render_template(template, scheme)
      const extension = content.match(
        /      <!-- BEGIN Codex extensions:[\s\S]*?      <!-- END Codex extensions\. -->\n/,
      )?.[0]
      assert.ok(extension)
      assert.match(extension, new RegExp(`<string>${inserted}</string>`))
      assert.match(extension, new RegExp(`<string>${deleted}</string>`))
    }
  })

  it('owns VSC colors per app while preserving default output', async () => {
    const templateRoot = path.resolve('asset/theme/template')
    const { errors, reporter } = createReporter()
    const schemes = await Promise.all([
      load_theme_scheme(reporter, 'vsc-dark-modern'),
      load_theme_scheme(reporter, 'vsc-light-modern'),
    ])

    for (const app of apps.filter(app => !['nvim', 'nvim-nvchad', 'nvim-stable'].includes(app.name))) {
      const defaultTemplate = fs.readFileSync(
        path.join(templateRoot, app.name, 'default.hbs'),
        'utf8',
      )
      const vscTemplate = fs.readFileSync(
        path.join(templateRoot, app.name, 'vsc.hbs'),
        'utf8',
      )
      assert.doesNotMatch(
        vscTemplate,
        /\b(?:unified|catppuccin|gruvbox|kanagawa|rosepine|tokyonight)\??\./,
        app.name,
      )

      // These apps have deliberate family-specific mappings.
      if (['bat', 'codex', 'kitty', 'tmux', 'zed'].includes(app.name)) {
        assert.notEqual(vscTemplate, defaultTemplate, app.name)
      } else {
        for (const scheme of schemes) {
          assert.ok(scheme)
          assert.equal(
            await render_template(vscTemplate, scheme),
            await render_template(defaultTemplate, scheme),
            `${app.name}/${scheme.variant}`,
          )
        }
      }
    }
    assert.equal(errors.length, 0)
  })
})

describe('theme scheme loading', () => {
  it('rejects a scheme that references a missing swatch', async t => {
    const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'theme-scheme-'))
    t.after(() => fs.rmSync(directory, { recursive: true, force: true }))
    const filepath = path.join(directory, 'demo-dark.json')
    fs.writeFileSync(filepath, JSON.stringify({
      theme: 'demo',
      variant: 'dark',
      opposite: '',
      darken: true,
      palette: {
        demo: { base: '#101010' },
        unified: { bg0: '{{base}}', fg0: '{{bsae}}', fg1: '{{toString}}' },
      },
    }))
    const { errors, reporter } = createReporter()

    assert.equal(await load_theme_scheme(reporter, 'demo-dark', directory), undefined)
    assert.deepEqual(errors, [[
      'Unresolved swatch references in scheme.',
      { theme: 'demo-dark', filepath, references: ['bsae', 'toString'] },
    ]])
  })
})

describe('theme template rendering', () => {
  it('renders falsy expression values as text', async () => {
    const { errors, reporter } = createReporter()
    const scheme = await load_theme_scheme(reporter, 'catppuccin-mocha')
    assert.equal(errors.length, 0)
    assert.ok(scheme)

    assert.equal(await render_template("{{0}}|{{false}}|{{''}}", scheme), '0|false|')
  })

  it('rejects with every distinct unresolved expression', async () => {
    const { errors, reporter } = createReporter()
    const scheme = await load_theme_scheme(reporter, 'catppuccin-mocha')
    assert.equal(errors.length, 0)
    assert.ok(scheme)

    const template = [
      'a = {{unified.bg9}}',
      'b = {{null}}',
      'c = {{unified.missing.value}}',
      'd = {{unified.bg0 unified.fg0}}',
      'e = {{unified.bg9}}',
    ].join('\n')
    await assert.rejects(render_template(template, scheme), error => {
      assert.ok(error instanceof Error)
      const [heading, ...failures] = error.message.split('\n')
      assert.equal(heading, 'Unresolved template expressions for catppuccin-mocha:')
      assert.equal(failures.length, 4)
      assert.equal(failures[0], '  {{unified.bg9}} evaluated to undefined')
      assert.equal(failures[1], '  {{null}} evaluated to null')
      assert.match(failures[2], /^ {2}\{\{unified\.missing\.value\}\} threw TypeError: /)
      assert.match(failures[3], /^ {2}\{\{unified\.bg0 unified\.fg0\}\} threw SyntaxError: /)
      return true
    })
  })

  // Rendering default.hbs for every scheme also enforces its cross-family contract.
  for (const app of apps) {
    it(`renders selected and default templates for every scheme: ${app.name}`, async () => {
      for (const theme of XDG_CONFIG_NODE_ASSET_THEMES) {
        const { errors, reporter } = createReporter()
        const scheme = await load_theme_scheme(reporter, theme)
        assert.equal(errors.length, 0, theme)
        assert.ok(scheme, theme)

        const templatePaths = new Set([
          resolve_app_template_filepath(app, scheme),
          path.resolve('asset/theme/template', app.name, 'default.hbs'),
        ])
        for (const templatePath of templatePaths) {
          await assert.doesNotReject(
            render_template(fs.readFileSync(templatePath, 'utf8'), scheme),
            templatePath,
          )
        }
      }
    })
  }
})

describe('theme app application', () => {
  it('does not apply any app when preparation rejects', async () => {
    const { errors, reporter } = createReporter()
    /** @type {string[]} */
    const applied = []
    const configuredApps = [{ name: 'ok' }, { name: 'failed' }]
    const result = await applyThemeToApps(
      reporter,
      /** @type {never} */ ({}),
      /** @type {never} */ (configuredApps),
      async (_reporter, app) => {
        if (app.name === 'failed') throw new Error('apply failed')
        return async () => {
          applied.push(app.name)
        }
      },
    )

    assert.equal(result, 'failed')
    assert.equal(errors.length, 1)
    assert.deepEqual(applied, [])
  })

  it('returns success when every configured app resolves', async () => {
    const { reporter } = createReporter()
    const result = await applyThemeToApps(
      reporter,
      /** @type {never} */ ({}),
      /** @type {never} */ ([{ name: 'ok' }]),
      async () => async () => {},
    )

    assert.equal(result, 'ok')
  })

  it('returns failure when a prepared application rejects', async () => {
    const { errors, reporter } = createReporter()
    const result = await applyThemeToApps(
      reporter,
      /** @type {never} */ ({}),
      /** @type {never} */ ([{ name: 'failed' }]),
      async () => async () => {
        throw new Error('apply failed')
      },
    )

    assert.equal(result, 'failed')
    assert.equal(errors.length, 1)
  })

  it('resets obsolete Ghostty shader state and applies all apps', async () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'ghostty-theme-apply-'))
    const { reporter } = createReporter()
    const configuredAlacritty = apps.find(app => app.name === 'alacritty')
    const configuredGhostty = apps.find(app => app.name === 'ghostty')
    assert.ok(configuredAlacritty)
    assert.ok(configuredGhostty)
    const alacritty = {
      ...configuredAlacritty,
      home: path.join(root, 'alacritty'),
      active: () => true,
      render: async () => 'new alacritty theme\n',
      after_apply: undefined,
    }
    const ghostty = {
      ...configuredGhostty,
      home: path.join(root, 'ghostty'),
      active: () => true,
      render: async () => 'new ghostty theme\n',
      after_apply: undefined,
    }

    try {
      fs.mkdirSync(path.join(ghostty.home, 'local'), { recursive: true })
      fs.writeFileSync(path.join(ghostty.home, 'local/theme.conf'), 'old theme\n')
      fs.writeFileSync(
        path.join(ghostty.home, 'local/shader.conf'),
        'custom-shader = ../shaders/dark/starfield.glsl\n',
      )

      const result = await applyThemeToApps(
        reporter,
        /** @type {never} */ ({ darken: false }),
        /** @type {never} */ ([alacritty, ghostty]),
      )

      assert.equal(result, 'ok')
      assert.equal(
        fs.readFileSync(path.join(alacritty.home, 'local/theme.toml'), 'utf8'),
        'new alacritty theme\n',
      )
      assert.equal(
        fs.readFileSync(path.join(ghostty.home, 'local/theme.conf'), 'utf8'),
        'new ghostty theme\n',
      )
      assert.equal(fs.readFileSync(path.join(ghostty.home, 'local/appearance'), 'utf8'), 'light\n')
      const backgroundConfig = fs.readFileSync(path.join(ghostty.home, 'local/shader.conf'), 'utf8').split('\n')
      assert.match(backgroundConfig[0], /^background-image = .*A-Summer-That-Never-Ends\.png$/)
      assert.deepEqual(backgroundConfig.slice(1), [
        'background-image-opacity = 0.12',
        '',
      ])
    } finally {
      fs.rmSync(root, { recursive: true, force: true })
    }
  })

  it('publishes the Kitty wallpaper together with the selected theme', async t => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'kitty-theme-apply-'))
    t.after(() => fs.rmSync(root, { recursive: true, force: true }))
    const configuredKitty = apps.find(app => app.name === 'kitty')
    assert.ok(configuredKitty?.apply)
    assert.equal(configuredKitty.after_apply, undefined)
    const kitty = { ...configuredKitty, home: root }

    await configuredKitty.apply(
      /** @type {never} */ (kitty),
      'theme\n',
      /** @type {never} */ ({ darken: true }),
      createReporter().reporter,
    )

    assert.equal(
      fs.readFileSync(path.join(root, 'local/theme.conf'), 'utf8'),
      `theme\n\n\nbackground_image ${path.resolve('asset/wallpaper/Flowerlit-Prayers.png')}\n`,
    )
  })
})

describe('atomic theme writes', () => {
  /** @param {import('node:test').TestContext} t */
  function createDirectory(t) {
    const directory = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'theme-write-')))
    t.after(() => fs.rmSync(directory, { recursive: true, force: true }))
    return directory
  }

  it('replaces a symlinked file through its target and keeps its mode', { skip: process.platform === 'win32' }, async t => {
    const directory = createDirectory(t)
    const target = path.join(directory, 'theme.conf')
    const link = path.join(directory, 'link.conf')
    fs.writeFileSync(target, 'old\n')
    fs.chmodSync(target, 0o640)
    fs.symlinkSync(target, link)
    const before = fs.statSync(target)

    await write_file_atomic(link, 'new\n')

    const after = fs.statSync(target)
    assert.equal(fs.lstatSync(link).isSymbolicLink(), true)
    assert.equal(fs.readFileSync(target, 'utf8'), 'new\n')
    assert.equal(after.mode & 0o777, 0o640)
    assert.notEqual(after.ino, before.ino)
    assert.deepEqual(fs.readdirSync(directory).sort(), ['link.conf', 'theme.conf'])
  })

  it('creates missing files and parents under the process umask', { skip: process.platform === 'win32' }, async t => {
    const target = path.join(createDirectory(t), 'local/theme.conf')
    const previous = process.umask(0o077)
    try {
      await write_file_atomic(target, 'theme\n')
    } finally {
      process.umask(previous)
    }

    assert.equal(fs.readFileSync(target, 'utf8'), 'theme\n')
    assert.equal(fs.statSync(target).mode & 0o777, 0o600)
  })

  it('replaces unchanged content so file watchers still reload', async t => {
    const target = path.join(createDirectory(t), 'theme.conf')
    fs.writeFileSync(target, 'same\n')
    const before = fs.statSync(target)

    await write_file_atomic(target, 'same\n')

    assert.equal(fs.readFileSync(target, 'utf8'), 'same\n')
    assert.notEqual(fs.statSync(target).ino, before.ino)
  })

  it('keeps the previous file and removes the staged copy when the rename fails', async t => {
    const directory = createDirectory(t)
    const target = path.join(directory, 'theme.conf')
    fs.writeFileSync(target, 'old\n')
    t.mock.method(fsPromises, 'rename', async () => {
      throw new Error('rename failed')
    })

    await assert.rejects(write_file_atomic(target, 'new\n'), /rename failed/)
    assert.equal(fs.readFileSync(target, 'utf8'), 'old\n')
    assert.deepEqual(fs.readdirSync(directory), ['theme.conf'])
  })
})

describe('theme generation', () => {
  it('adds app and template context to render failures', async () => {
    const { reporter } = createReporter()
    const app = {
      name: 'tmux',
      local: 'local/theme.tmux.conf',
      active: () => true,
      render: async () => {
        throw new Error('render failed')
      },
    }

    await assert.rejects(
      prepare_theme_per_app(
        reporter,
        /** @type {never} */ (app),
        /** @type {never} */ ({ theme: 'catppuccin', variant: 'mocha' }),
      ),
      error => {
        assert.ok(error instanceof Error)
        assert.equal(
          error.message,
          'Failed to render theme catppuccin-mocha for app tmux: ' +
            path.resolve('asset/theme/template/tmux/catppuccin.hbs'),
        )
        assert.ok(error.cause instanceof Error)
        assert.equal(error.cause.message, 'render failed')
        return true
      },
    )
  })

  it('rejects schemes that cannot be loaded and skips after_gen', async () => {
    const { reporter } = createReporter()
    let afterGenCalls = 0
    const app = {
      name: 'tmux',
      active: () => true,
      after_gen: async () => {
        afterGenCalls += 1
      },
    }

    await assert.rejects(
      gen_themes_per_app(reporter, /** @type {never} */ (app), async () => undefined),
      error => {
        assert.ok(error instanceof AggregateError)
        assert.equal(error.message, 'Failed to generate themes for app: tmux')
        assert.deepEqual(
          error.errors.map(reason => reason.message),
          XDG_CONFIG_NODE_ASSET_THEMES.map(theme => `Cannot load theme scheme: ${theme}`),
        )
        return true
      },
    )
    assert.equal(afterGenCalls, 0)
  })

  it('reports each failed app separately and returns failure', async () => {
    const { errors, reporter } = createReporter()
    const failure = new AggregateError(
      [new Error('render failed')],
      'Failed to generate themes for app: failed',
    )
    /** @type {string[]} */
    const generated = []
    const result = await genThemesForApps(
      reporter,
      /** @type {never} */ ([{ name: 'ok' }, { name: 'failed' }]),
      async (_reporter, app) => {
        if (app.name === 'failed') throw failure
        generated.push(app.name)
      },
    )

    assert.equal(result, 'failed')
    assert.deepEqual(generated, ['ok'])
    // A direct argument keeps nested errors visible in console output.
    assert.deepEqual(errors, [['Errors encountered:', failure]])
  })

  it('returns success when every app generates', async () => {
    const { errors, reporter } = createReporter()
    const result = await genThemesForApps(
      reporter,
      /** @type {never} */ ([{ name: 'ok' }]),
      async () => {},
    )

    assert.equal(result, 'ok')
    assert.equal(errors.length, 0)
  })
})

describe('theme reload failures', () => {
  it('skips a reload whose command is not installed', async () => {
    const { reporter } = createReporter()

    await reload_app({ name: 'demo' }, () => exec({ reporter, cmd: 'theme-reload-missing-command', silent: true }))
  })

  it('reports the exit code and stderr of a failed reload', async () => {
    const { reporter } = createReporter()

    await assert.rejects(
      reload_app({ name: 'demo' }, () => exec({
        reporter,
        cmd: process.execPath,
        args: ['-e', 'console.error("reload broke"); process.exit(3)'],
        silent: true,
      })),
      error => {
        assert.ok(error instanceof ThemeReloadError)
        assert.equal(
          error.message,
          `Failed to reload demo: Command failed with code 3: ${process.execPath}\nreload broke`,
        )
        return true
      },
    )
  })

  it('keeps a theme applied when only reloads fail', async () => {
    const { errors, warnings, reporter } = createReporter()
    const reloadFailure = new ThemeReloadError('tmux', new Error('script failed'))
    const result = await applyThemeToApps(
      reporter,
      /** @type {never} */ ({}),
      /** @type {never} */ ([{ name: 'ok' }, { name: 'tmux' }]),
      async (_reporter, app) => async () => {
        if (app.name === 'tmux') throw reloadFailure
      },
    )

    assert.equal(result, 'reload-failed')
    assert.deepEqual(warnings, [['Failed to reload tmux: script failed']])
    assert.equal(errors.length, 0)
  })

  it('fails when an app fails for a reason other than its reload', async () => {
    const { errors, warnings, reporter } = createReporter()
    const failure = new Error('write failed')
    const result = await applyThemeToApps(
      reporter,
      /** @type {never} */ ({}),
      /** @type {never} */ ([{ name: 'tmux' }, { name: 'kitty' }]),
      async (_reporter, app) => async () => {
        throw app.name === 'tmux' ? new ThemeReloadError('tmux', new Error('script failed')) : failure
      },
    )

    assert.equal(result, 'failed')
    assert.deepEqual(warnings, [['Failed to reload tmux: script failed']])
    assert.deepEqual(errors, [['Errors encountered:', failure]])
  })

  it('reports post-generation reload failures as warnings', async () => {
    const { errors, warnings, reporter } = createReporter()
    const result = await genThemesForApps(
      reporter,
      /** @type {never} */ ([{ name: 'bat' }]),
      async () => {
        throw new ThemeReloadError('bat', new Error('cache build failed'))
      },
    )

    assert.equal(result, 'reload-failed')
    assert.deepEqual(warnings, [['Failed to reload bat: cache build failed']])
    assert.equal(errors.length, 0)
  })
})
