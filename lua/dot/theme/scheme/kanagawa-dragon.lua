--- kanagawa-dragon

---@type stl.t.theme.IScheme
local M = {
  theme = "kanagawa",
  variant = "dragon",
  opposite = nil,
  darken = true,
  -- stylua: ignore start
  palette = {
    unified = {
      none          = "none",

      bg0           = "#181616",
      bg1           = "#12120F",
      bg2           = "#282727",
      bg3           = "#303632",
      bg4           = "#50534E",

      fg0           = "#C5C9C5",
      fg1           = "#C5C9C5",
      fg2           = "#A6A69C",
      fg3           = "#9E9B93",
      fg4           = "#8F968B",

      red           = "#D58C84",
      green         = "#87A987",
      yellow        = "#C4B28A",
      blue          = "#8BA4B0",
      purple        = "#A49AB2",
      aqua          = "#8EA4A2",
      orange        = "#BF9D85",

      brightRed     = "#D58C84",
      brightGreen   = "#87A987",
      brightYellow  = "#C4B28A",
      brightBlue    = "#949FB5",
      brightPurple  = "#B4A7BF",
      brightAqua    = "#8EA4A2",
      brightOrange  = "#BF9D85",

      grey          = "#8F968B",
      pink          = "#AE9AAC",

      diffDel       = "#322322",
      diffDelInline = "#5B3B38",
      diffAdd       = "#262E26",
      diffAddInline = "#3F4D3E",
    },
  },
  -- stylua: ignore end
}

return M
