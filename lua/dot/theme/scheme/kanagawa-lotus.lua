--- kanagawa-lotus

---@type stl.t.theme.IScheme
local M = {
  theme = "kanagawa",
  variant = "lotus",
  opposite = "wave",
  darken = false,
  -- stylua: ignore start
  palette = {
    unified = {
      none          = "none",

      bg0           = "#F2ECBC",
      bg1           = "#E5DDB0",
      bg2           = "#DCD5AC",
      bg3           = "#D5D6CE",
      bg4           = "#ACA99A",

      fg0           = "#38384D",
      fg1           = "#38384D",
      fg2           = "#545464",
      fg3           = "#5D5C50",
      fg4           = "#69675A",

      red           = "#A1364B",
      green         = "#4A6037",
      yellow        = "#655A35",
      blue          = "#3E5A87",
      purple        = "#624C83",
      aqua          = "#3F6058",
      orange        = "#914600",

      brightRed     = "#A1364B",
      brightGreen   = "#45633F",
      brightYellow  = "#6A5A36",
      brightBlue    = "#355D7A",
      brightPurple  = "#584F8C",
      brightAqua    = "#3B625C",
      brightOrange  = "#914600",

      grey          = "#5D5C50",
      pink          = "#8E3F62",

      diffDel       = "#EEDBC1",
      diffDelInline = "#E0B8A5",
      diffAdd       = "#DEE6B6",
      diffAddInline = "#BCD0A6",
    },
  },
  -- stylua: ignore end
}

return M
