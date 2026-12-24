--- tokyonight-day

---@type stl.t.theme.IScheme
local M = {
  theme = "tokyonight",
  variant = "day",
  opposite = "storm",
  darken = false,
  -- stylua: ignore start
  palette = {
    unified = {
      none          = "none",

      bg0           = "#e1e2e7",
      bg1           = "#d0d5e3",
      bg2           = "#d5d9e4",
      bg3           = "#ccd1df",
      bg4           = "#9ca6be",

      fg0           = "#293552",
      fg1           = "#293552",
      fg2           = "#445270",
      fg3           = "#4d5974",
      fg4           = "#56627e",

      red           = "#a21d49",
      green         = "#3e5d2c",
      yellow        = "#6b4d25",
      blue          = "#254e96",
      purple        = "#663999",
      aqua          = "#0f586f",
      orange        = "#7d4005",

      brightRed     = "#a21d49",
      brightGreen   = "#2e5c54",
      brightYellow  = "#705021",
      brightBlue    = "#155770",
      brightPurple  = "#663c9b",
      brightAqua    = "#2e5c54",
      brightOrange  = "#7d4005",

      grey          = "#4d5974",
      pink          = "#943468",

      diffDel       = "#e3d4dc",
      diffDelInline = "#d5b7c5",
      diffAdd       = "#d1ddd9",
      diffAddInline = "#b0c9c4",
    },
  },
  -- stylua: ignore end
}

return M
