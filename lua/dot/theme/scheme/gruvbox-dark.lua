--- gruvbox-dark

---@type stl.t.theme.IScheme
local M = {
  theme = "gruvbox",
  variant = "dark",
  opposite = "light",
  darken = true,
  -- stylua: ignore start
  palette = {
    unified = {
      none          = "none",

      bg0           = "#32302F",
      bg1           = "#3C3836",
      bg2           = "#504945",
      bg3           = "#665C54",
      bg4           = "#7C6F64",

      fg0           = "#F2E5BC",
      fg1           = "#EBDBB2",
      fg2           = "#D5C4A1",
      fg3           = "#BDAE93",
      fg4           = "#A89984",

      red           = "#CC241D",
      green         = "#98971A",
      yellow        = "#D79921",
      blue          = "#458588",
      purple        = "#B16286",
      aqua          = "#689D6A",
      orange        = "#D65D0E",

      brightRed     = "#FB4934",
      brightGreen   = "#B8BB26",
      brightYellow  = "#FABD2F",
      brightBlue    = "#83A598",
      brightPurple  = "#D3869B",
      brightAqua    = "#8EC07C",
      brightOrange  = "#FE8019",

      grey          = "#928374",
      pink          = "#D3869B",

      diffDel       = "#532020",
      diffDelInline = "#722824",
      diffAdd       = "#565B2F",
      diffAddInline = "#3F4531",
    },
  },
  -- stylua: ignore end
}

return M
