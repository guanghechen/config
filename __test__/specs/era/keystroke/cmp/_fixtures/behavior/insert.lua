---@diagnostic disable-next-line: unused-local
local __module_name__ = "__test__.specs.era.keystroke.cmp._fixtures.behavior.insert" ---@type string

-- Completion behavior cases: payload, keys and the state each step must reach. The expectations were checked
-- against the frozen Blink 1.10.2 configuration during the migration; cases only the removed differential runner
-- covered were recorded from Era and later reviewed against the completion design, plain Neovim for native keys and
-- Blink's preview prefix. Only listed fields are compared, so a state that must be off is listed as false.

-- The menu over the typed "al" with its first candidate selected and nothing inserted yet.
local MENU = {
  menu = true,
  labels = { "alpha", "alpine" },
  selected = "alpha",
  lines = { "al" },
  cursor = { 1, 2 },
  mode = "i",
  snippet = false,
}
-- The second candidate previewed in place of "al".
local PREVIEW = {
  menu = true,
  labels = { "alpha", "alpine" },
  selected = "alpine",
  lines = { "alpine" },
  cursor = { 1, 6 },
  mode = "i",
  snippet = false,
}
-- The menu over "al" with no candidate selected.
local UNSELECTED = {
  menu = true,
  labels = { "alpha", "alpine" },
  selected = false,
  lines = { "al" },
  cursor = { 1, 2 },
  mode = "i",
  snippet = false,
}
-- An empty line in Insert mode, without a menu.
local EMPTY = { menu = false, lines = { "" }, cursor = { 1, 0 }, mode = "i", snippet = false }
-- "x" typed where there are no candidates.
local TYPED = { menu = false, lines = { "x" }, cursor = { 1, 1 }, mode = "i", snippet = false }
-- "al" ended by a new line.
local NEW_LINE = { menu = false, lines = { "al", "" }, cursor = { 2, 0 }, mode = "i", snippet = false }

return {
  {
    name = "null_insertion_falls_back_to_label",
    options = { items = { { label = "alpha", insertText = vim.NIL, kind = 6 } } },
    steps = { "ial", "<C-y>" },
    expect = {
      { menu = true, labels = { "alpha" }, selected = "alpha", lines = { "al" } },
      { menu = false, lines = { "alpha" } },
    },
  },
  {
    name = "compound_lsp_default_accept",
    options = {
      filetype = "html",
      items = {
        {
          label = "div>ul>li",
          kind = 10,
          textEdit = {
            range = { start = { line = 0, character = 0 }, ["end"] = { line = 0, character = 9 } },
            newText = "<div><ul><li></li></ul></div>",
          },
        },
        {
          label = "link",
          kind = 10,
          textEdit = {
            range = { start = { line = 0, character = 0 }, ["end"] = { line = 0, character = 9 } },
            newText = '<div><ul><link href=""></ul></div>',
          },
        },
      },
    },
    steps = { "idiv>ul>li", "<C-y>" },
    expect = {
      { menu = true, labels = { "div>ul>li", "link" }, selected = "div>ul>li" },
      { menu = false, lines = { "<div><ul><li></li></ul></div>" } },
    },
  },
  {
    name = "provider_order_without_sort_text",
    options = {
      items = { { label = "beta", filterText = "al", kind = 6 }, { label = "alpha", filterText = "al", kind = 6 } },
    },
    steps = { "ial", "<C-y>" },
    expect = {
      { menu = true, labels = { "beta", "alpha" }, selected = "beta" },
      { lines = { "beta" } },
    },
  },
  {
    name = "lowercase_candidate_preference",
    options = { items = { { label = "getClientUrl", kind = 6 }, { label = "get_current_user", kind = 6 } } },
    steps = { "igcu", "<C-y>" },
    expect = {
      { selected = "get_current_user" },
      { lines = { "get_current_user" } },
    },
  },
  {
    name = "uppercase_candidate_preference",
    options = { items = { { label = "getClientUrl", kind = 6 }, { label = "get_current_user", kind = 6 } } },
    steps = { "iGCU", "<C-y>" },
    expect = {
      { selected = "getClientUrl" },
      { lines = { "getClientUrl" } },
    },
  },
  {
    name = "empty_query_uses_history",
    options = { items = { { label = "alpha", kind = 6 }, { label = "beta", kind = 6 } } },
    steps = { "ib", "<C-y>", "<C-w>", "a", "<BS>" },
    expect = { [5] = { menu = true, labels = { "beta", "alpha" }, selected = "beta", lines = { "" } } },
  },
  {
    name = "buffer_fallback_with_primary_items",
    options = { buffer = true, lines = { "", "albatross" }, items = { { label = "alpha", kind = 6 } } },
    steps = { "ial" },
    expect = { { menu = true, labels = { "alpha" }, selected = "alpha" } },
  },
  {
    name = "buffer_fallback_without_primary_items",
    options = { buffer = true, lines = { "", "albatross" }, items = {} },
    steps = { "ial" },
    expect = { { menu = true, labels = { "albatross" }, selected = "albatross" } },
  },
  {
    name = "insert_enter",
    steps = { "i", "al", "<Esc>", "a" },
    expect = {
      EMPTY,
      MENU,
      { menu = false, lines = { "al" }, cursor = { 1, 1 }, mode = "n", snippet = false },
      { menu = false, lines = { "al" }, cursor = { 1, 2 }, mode = "i", snippet = false },
    },
  },
  {
    name = "enter_existing_word",
    options = { lines = { "al" } },
    steps = { "A", "<C-space>" },
    expect = { { menu = false }, { menu = true, selected = "alpha", lines = { "al" } } },
  },
  {
    name = "space_and_punctuation",
    steps = { "ial", " ", "<BS>", ";", "<BS>" },
    expect = {
      MENU,
      { menu = false, lines = { "al " }, cursor = { 1, 3 }, mode = "i", snippet = false },
      MENU,
      { menu = false, lines = { "al;" }, cursor = { 1, 3 }, mode = "i", snippet = false },
      MENU,
    },
  },
  {
    name = "backspace_empty",
    steps = { "ia", "<BS>" },
    expect = { { menu = true }, { menu = true, lines = { "" }, labels = { "alpha", "alpine" } } },
  },
  {
    name = "blocked_server_triggers",
    options = { triggers = { ".", " ", "(" } },
    steps = { "i ", "(", "<Esc>", "A" },
    expect = { { menu = false }, { menu = true }, { menu = false }, { menu = false } },
  },
  {
    name = "data_run_opens_menu_on_request",
    options = { lines = { string.rep("iVBORw0KGgoAAAANSUhEUg+/", 12) } },
    steps = { "A", "al", "<C-space>" },
    expect = { { menu = false }, { menu = false }, { menu = true, labels = { "alpha", "alpine" } } },
  },
  {
    name = "member_trigger",
    options = { lines = { "obj." } },
    steps = { "A", "<C-h>", "<Left>", "<Right>" },
    expect = { { menu = true }, { menu = false }, { menu = false }, { menu = false } },
  },
  {
    name = "cursor_in_query",
    steps = { "ial", "<Left>", "<Right>", "<Home>", "<Right>" },
    expect = {
      MENU,
      { menu = false, lines = { "al" }, cursor = { 1, 1 }, mode = "i", snippet = false },
      { menu = false, lines = { "al" }, cursor = { 1, 2 }, mode = "i", snippet = false },
      { menu = false, lines = { "al" }, cursor = { 1, 0 }, mode = "i", snippet = false },
      { menu = false, lines = { "al" }, cursor = { 1, 1 }, mode = "i", snippet = false },
    },
  },
  {
    name = "hidden_cursor",
    options = { lines = { "al" } },
    steps = { "A", "<Left>", "<Right>", "<BS>" },
    expect = { { menu = false }, { menu = false }, { menu = false }, { menu = true } },
  },
  {
    name = "backspace_whitespace",
    steps = { "ial ", " ", "<BS>", "<BS>" },
    expect = {
      { menu = false, lines = { "al " }, cursor = { 1, 3 }, mode = "i", snippet = false },
      { menu = false, lines = { "al  " }, cursor = { 1, 4 }, mode = "i", snippet = false },
      {
        menu = true,
        labels = { "alpha", "alpine" },
        selected = "alpha",
        lines = { "al " },
        cursor = { 1, 3 },
        mode = "i",
        snippet = false,
      },
      MENU,
    },
  },
  {
    name = "delete_word",
    steps = { "ial", "<C-w>", "a", "<C-h>", "<C-w>" },
    expect = {
      MENU,
      EMPTY,
      {
        menu = true,
        labels = { "alpha", "alpine" },
        selected = "alpha",
        lines = { "a" },
        cursor = { 1, 1 },
        mode = "i",
        snippet = false,
      },
      { menu = false, lines = { "a" }, cursor = { 1, 1 }, mode = "i", snippet = false },
      EMPTY,
    },
  },
  {
    name = "hyphen_keyword",
    options = { items = { { label = "foo-bar", kind = 6 } } },
    steps = { "ifo-", "b", "<C-y>" },
    expect = { [3] = { menu = false, lines = { "foo-bar" } } },
  },
  { name = "leading_hyphen", steps = { "i-", "al", "<C-y>" }, expect = { [3] = { lines = { "-alpha" } } } },
  {
    name = "accept_trigger",
    options = { items = { { label = "alpha", insertText = "alpha.", kind = 6 } } },
    steps = { "ial", "<C-y>", "<C-h>" },
    expect = { [2] = { menu = true, lines = { "alpha." } }, [3] = { menu = false, lines = { "alpha." } } },
  },
  {
    name = "accept_blocked_trigger",
    options = { triggers = { "(" }, items = { { label = "alpha", insertText = "alpha(", kind = 6 } } },
    steps = { "ial", "<C-y>", "<BS>" },
    expect = { [2] = { menu = false, lines = { "alpha(" } }, [3] = { menu = true } },
  },
  {
    name = "navigation_cycle",
    steps = { "ial", "<Tab>", "<Tab>", "<Tab>", "<S-Tab>", "<S-Tab>" },
    expect = {
      MENU,
      PREVIEW,
      UNSELECTED,
      {
        menu = true,
        labels = { "alpha", "alpine" },
        selected = "alpha",
        lines = { "alpha" },
        cursor = { 1, 5 },
        mode = "i",
        snippet = false,
      },
      UNSELECTED,
      PREVIEW,
    },
  },
  {
    name = "accept_and_undo",
    steps = { "ial", "<C-y>", "<Esc>", "u", "<C-r>" },
    expect = {
      MENU,
      { menu = false, lines = { "alpha" }, cursor = { 1, 5 }, mode = "i", snippet = false },
      { menu = false, lines = { "alpha" }, cursor = { 1, 4 }, mode = "n", snippet = false },
      { menu = false, lines = { "al" }, cursor = { 1, 1 }, mode = "n", snippet = false },
      { menu = false, lines = { "alpha" }, cursor = { 1, 2 }, mode = "n", snippet = false },
    },
  },
  {
    name = "enter_with_default_selection",
    steps = { "ial", "<CR>" },
    expect = { MENU, NEW_LINE },
  },
  {
    name = "enter_accepts_selection",
    steps = { "ial", "<Tab>", "<CR>" },
    expect = {
      [2] = PREVIEW,
      [3] = { menu = false, lines = { "alpine" }, cursor = { 1, 6 }, mode = "i", snippet = false },
    },
  },
  {
    name = "enter_after_deselect",
    steps = { "ial", "<Up>", "<CR>" },
    expect = { [2] = UNSELECTED, [3] = NEW_LINE },
  },
  {
    name = "enter_fallback",
    options = { items = {} },
    steps = { "ix", "<CR>" },
    expect = {
      TYPED,
      { menu = false, lines = { "x", "" }, cursor = { 2, 0 }, mode = "i", snippet = false },
    },
  },
  {
    name = "tab_fallback",
    options = { items = {} },
    steps = { "ix", "<Tab>", "<S-Tab>" },
    expect = {
      TYPED,
      { menu = false, lines = { "x\t" }, cursor = { 1, 2 }, mode = "i", snippet = false },
      { menu = false, lines = { "x\t\t" }, cursor = { 1, 3 }, mode = "i", snippet = false },
    },
  },
  {
    name = "inline_priority",
    options = { inline = true },
    steps = { "ial", "<C-y>", "<C-l>", "<Tab>" },
    expect = {
      vim.tbl_extend("force", MENU, { inline_calls = 0 }),
      vim.tbl_extend("force", MENU, { inline_calls = 1 }),
      vim.tbl_extend("force", MENU, { inline_calls = 2 }),
      vim.tbl_extend("force", PREVIEW, { inline_calls = 2 }),
    },
  },
  {
    name = "mapping_fallback",
    options = {
      items = {},
      mappings = { { mode = "i", key = "<C-j>", result = "j" }, { mode = "i", key = "<C-k>", result = "k" } },
    },
    steps = { "ix", "<C-j>", "<C-k>", "<C-h>" },
    expect = {
      TYPED,
      { menu = false, lines = { "xj" }, cursor = { 1, 2 }, mode = "i", snippet = false, fallback_calls = { "<C-j>" } },
      {
        menu = false,
        lines = { "xjk" },
        cursor = { 1, 3 },
        mode = "i",
        snippet = false,
        fallback_calls = { "<C-j>", "<C-k>" },
      },
      {
        menu = false,
        lines = { "xj" },
        cursor = { 1, 2 },
        mode = "i",
        snippet = false,
        fallback_calls = { "<C-j>", "<C-k>" },
      },
    },
  },
  {
    name = "mapping_only_fallback",
    options = { items = {} },
    steps = { "ix", "<C-j>", "<C-k>" },
    expect = { TYPED, TYPED, TYPED },
  },
  {
    name = "disabled_completion_newline",
    options = { filetype = "gitcommit", items = {} },
    steps = { "iabc<C-j>def" },
    expect = { { menu = false, lines = { "abc", "def" } } },
  },
  {
    name = "disabled_completion_digraph",
    options = { filetype = "gitcommit", items = {} },
    steps = { "i<C-k>ae" },
    expect = { { menu = false, lines = { "æ" } } },
  },
  {
    name = "stale_response_on_leave",
    options = { delay_ms = 150 },
    steps = { { keys = "ial", wait_ms = 20 }, { keys = "<Esc>", wait_ms = 250 } },
    expect = { [2] = { mode = "n", menu = false, documentation = false } },
  },
  {
    name = "directory_accept",
    options = { triggers = { "/" }, items = { { label = "assets/", kind = 19 } } },
    steps = { "ias", "<C-y>" },
    expect = {
      {
        menu = true,
        labels = { "assets/" },
        selected = "assets/",
        lines = { "as" },
        cursor = { 1, 2 },
        mode = "i",
        snippet = false,
      },
      {
        menu = true,
        labels = { "assets/" },
        selected = "assets/",
        lines = { "assets/" },
        cursor = { 1, 7 },
        mode = "i",
        snippet = false,
      },
    },
  },
}
