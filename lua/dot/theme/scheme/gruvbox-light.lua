--- gruvbox-light

---@type stl.t.theme.IScheme
local M = {
  theme = "gruvbox",
  variant = "light",
  opposite = "dark",
  darken = false,
  -- stylua: ignore start
  palette = {
    unified = {
      none          = "none",

      bg0           = "#F2E5BC",
      bg1           = "#EBDBB2",
      bg2           = "#D5C4A1",
      bg3           = "#BDAE93",
      bg4           = "#A89984",

      fg0           = "#32302F",
      fg1           = "#3C3836",
      fg2           = "#504945",
      fg3           = "#665C54",
      fg4           = "#7C6F64",

      red           = "#CC241D",
      green         = "#98971A",
      yellow        = "#D79921",
      blue          = "#458588",
      purple        = "#B16286",
      aqua          = "#689D6A",
      orange        = "#D65D0E",

      brightRed     = "#9D0006",
      brightGreen   = "#79740E",
      brightYellow  = "#B57614",
      brightBlue    = "#076678",
      brightPurple  = "#8F3F71",
      brightAqua    = "#427B58",
      brightOrange  = "#AF3A03",

      grey          = "#928374",
      pink          = "#B16286",

      diffDel       = "#FCC19F",
      diffDelInline = "#EB9D82",
      diffAdd       = "#E8E6B0",
      diffAddInline = "#D3D192",
    },
  },
  -- stylua: ignore end
}

return M
