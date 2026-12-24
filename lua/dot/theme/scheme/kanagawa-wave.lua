--- kanagawa-wave

---@type stl.t.theme.IScheme
local M = {
  theme = "kanagawa",
  variant = "wave",
  opposite = "lotus",
  darken = true,
  -- stylua: ignore start
  palette = {
    unified = {
      none          = "none",

      bg0           = "#1F1F28",
      bg1           = "#16161D",
      bg2           = "#2A2A37",
      bg3           = "#223249",
      bg4           = "#54546D",

      fg0           = "#DCD7BA",
      fg1           = "#DCD7BA",
      fg2           = "#C8C093",
      fg3           = "#AFAC9A",
      fg4           = "#9B9A8C",

      red           = "#ED7D86",
      green         = "#98BB6C",
      yellow        = "#E6C384",
      blue          = "#7E9CD8",
      purple        = "#AC96CC",
      aqua          = "#7AA89F",
      orange        = "#FFA066",

      brightRed     = "#FF7880",
      brightGreen   = "#98BB6C",
      brightYellow  = "#E6C384",
      brightBlue    = "#7FB4CA",
      brightPurple  = "#B8B4D0",
      brightAqua    = "#A3D4D5",
      brightOrange  = "#FFA066",

      grey          = "#9B9A8C",
      pink          = "#D98BA3",

      diffDel       = "#43242B",
      diffDelInline = "#633841",
      diffAdd       = "#2B3328",
      diffAddInline = "#405137",
    },
  },
  -- stylua: ignore end
}

return M
