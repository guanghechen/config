--- tokyonight-night

---@type stl.t.theme.IScheme
local M = {
  theme = "tokyonight",
  variant = "night",
  opposite = "day",
  darken = true,
  -- stylua: ignore start
  palette = {
    unified = {
      none          = "none",

      bg0           = "#1a1b26",
      bg1           = "#16161e",
      bg2           = "#292e42",
      bg3           = "#30374e",
      bg4           = "#48536f",

      fg0           = "#c0caf5",
      fg1           = "#c0caf5",
      fg2           = "#a9b1d6",
      fg3           = "#a0a9cb",
      fg4           = "#8994b5",

      red           = "#f78498",
      green         = "#9ece6a",
      yellow        = "#e0af68",
      blue          = "#7aa2f7",
      purple        = "#bb9af7",
      aqua          = "#7dcfff",
      orange        = "#ff9e64",

      brightRed     = "#ff899d",
      brightGreen   = "#73daca",
      brightYellow  = "#e0af68",
      brightBlue    = "#2ac3de",
      brightPurple  = "#c7a9ff",
      brightAqua    = "#73daca",
      brightOrange  = "#ff9e64",

      grey          = "#959fc2",
      pink          = "#e68fca",

      diffDel       = "#3e2836",
      diffDelInline = "#613849",
      diffAdd       = "#20343e",
      diffAddInline = "#30505d",
    },
  },
  -- stylua: ignore end
}

return M
