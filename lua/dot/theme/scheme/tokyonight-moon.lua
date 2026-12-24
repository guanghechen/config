--- tokyonight-moon

---@type stl.t.theme.IScheme
local M = {
  theme = "tokyonight",
  variant = "moon",
  opposite = "day",
  darken = true,
  -- stylua: ignore start
  palette = {
    unified = {
      none          = "none",

      bg0           = "#222436",
      bg1           = "#1e2030",
      bg2           = "#2f334d",
      bg3           = "#343b54",
      bg4           = "#4c5878",

      fg0           = "#c8d3f5",
      fg1           = "#c8d3f5",
      fg2           = "#aab6df",
      fg3           = "#a4afd5",
      fg4           = "#8e9bc1",

      red           = "#ff8590",
      green         = "#c3e88d",
      yellow        = "#ffc777",
      blue          = "#82aaff",
      purple        = "#c099ff",
      aqua          = "#86e1fc",
      orange        = "#ff966c",

      brightRed     = "#ff8d94",
      brightGreen   = "#4fd6be",
      brightYellow  = "#ffc777",
      brightBlue    = "#65bcff",
      brightPurple  = "#caabff",
      brightAqua    = "#4fd6be",
      brightOrange  = "#ff966c",

      grey          = "#9da7ce",
      pink          = "#fca7ea",

      diffDel       = "#432e40",
      diffDelInline = "#653d55",
      diffAdd       = "#293b47",
      diffAddInline = "#365468",
    },
  },
  -- stylua: ignore end
}

return M
