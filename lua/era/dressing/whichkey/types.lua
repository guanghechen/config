---@diagnostic disable-next-line: unused-local
local __module_name__ = "era.dressing.whichkey.types" ---@type string

---@meta

---@alias era.dressing.whichkey.Mode
---| "n"
---| "x"
---| "s"
---| "i"
---| "c"
---| "t"

---@alias era.dressing.whichkey.Color
---| "red"
---| "green"
---| "blue"
---| "cyan"
---| "yellow"
---| "orange"
---| "purple"
---| "grey"
---| "azure"

---@class era.dressing.whichkey.IIcon
---@field public icon                   string
---@field public color                  ?era.dressing.whichkey.Color
---@field public hl                     ?string
---@field public cat                    ?string
---@field public name                   ?string

---@class era.dressing.whichkey.IMapping
---@field public [1]                    string                                                                  -- lhs (key sequence)
---@field public [2]                    (string|fun(): nil)?                                                    -- rhs or description
---@field public desc                   string?                                                                 -- description
---@field public mode                   (string|era.dressing.whichkey.Mode[])?                                               -- modes this mapping applies to
---@field public group                  string?                                                                 -- group name for prefix keys
---@field public icon                   era.dressing.whichkey.IIcon?                                                         -- icon configuration
---@field public nowait                 boolean?                                                                -- execute immediately without waiting for timeoutlen
---@field public proxy                  string?                                                                 -- proxy prefix (e.g., "<c-w>" for "<leader>w")

---@class era.dressing.whichkey.IDisable
---@field public ft                     string[]?                       -- disable for these filetypes

---@class era.dressing.whichkey.ISetupOpts
---@field public disable                era.dressing.whichkey.IDisable?              -- disable settings
---@field public spec                   era.dressing.whichkey.IMapping[]?            -- initial mappings

---@class era.dressing.whichkey.IAddOpts
---@field public mode                   era.dressing.whichkey.Mode[]?                -- default modes if not specified in mapping

---@class era.dressing.whichkey.INode
---@field public key                    string                          -- single key (e.g., "a")
---@field public lhs                    string                          -- full key sequence (e.g., "<leader>a")
---@field public desc                   string                          -- description
---@field public icon                   era.dressing.whichkey.IIcon?                 -- icon configuration
---@field public is_group               boolean                         -- whether this is a group
---@field public rhs                    string?                         -- right hand side string (for feedkeys)
---@field public action                 fun()?                          -- wk spec defined action (direct call)
---@field public nowait                 boolean?                        -- execute immediately without waiting for timeoutlen
---@field public proxy                  string?                         -- proxy prefix
---@field public children               table<string, era.dressing.whichkey.INode>   -- child nodes

---@class era.dressing.whichkey.IViewItem
---@field public key                    string                          -- display key
---@field public desc                   string                          -- description
---@field public icon                   string?                         -- icon text
---@field public icon_hl                string?                         -- icon highlight group
---@field public is_group               boolean                         -- whether this is a group

---@class era.dressing.whichkey.ILayout
---@field public grid                   era.dressing.whichkey.IViewItem[][]          -- 2D grid of items [row][col]
---@field public rows                   integer                         -- number of rows
---@field public cols                   integer                         -- number of columns
---@field public col_width              integer                         -- width of each column
---@field public key_width              integer                         -- max key width for alignment
---@field public content_width          integer                         -- total content width for popup sizing
