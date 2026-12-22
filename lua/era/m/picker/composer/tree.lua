---@diagnostic disable: invisible
---@diagnostic disable-next-line: unused-local
local __module_name__ = "era.m.picker.composer.tree" ---@type string

---@alias era.m.picker.composer.tree.IOnAttached
---| fun(self: era.m.picker.TreeComposer, rootuuid: string): nil

---@alias era.m.picker.composer.tree.IOnClosed
---| fun(self: era.m.picker.TreeComposer): nil

---@alias era.m.picker.composer.tree.IOnConfirm
---| fun(self: era.m.picker.TreeComposer, uuids: string[]|nil): nil

---@alias era.m.picker.composer.tree.IOnDisposed
---| fun(): nil

---@alias era.m.picker.composer.tree.IOnEnter
---| fun(self: era.m.picker.TreeComposer, nodeuuid: string): boolean

---@alias era.m.picker.composer.tree.IOnFocused
---| fun(self: era.m.picker.TreeComposer): nil

---@alias era.m.picker.composer.tree.IOnHidden
---| fun(self: era.m.picker.TreeComposer): nil
---
---@alias era.m.picker.composer.tree.IOnRefresh
---| fun(self: era.m.picker.TreeComposer, force: boolean): nil

---@class era.m.picker.composer.tree.actions
---@field public attach_node            fun(): nil
---@field public attach_parent          fun(): nil
---@field public goto_lnum_lastchild    fun(): nil
---@field public goto_lnum_parent       fun(): nil
---@field public mark_node_invisible    fun(): nil
---@field public mark_subroot_invisible fun(): nil
---@field public open_node              fun(): nil
---@field public advance_node           fun(): nil
---@field public collapse_node          fun(): nil
---@field public collapse_node_recursively fun(): nil
---@field public expand_node_recursively fun(): nil
---@field public toggle_node            fun(): nil
---@field public toggle_selection       fun(): nil

---@alias era.m.picker.composer.tree.INodeSorter
---| fun(left: table, right: table): boolean

----------------------------------------------------------------------------------------------------

---@class era.m.picker.ITreeComposerProps
---@field public uuid                   ?string
---@field public name                   string
---@field public permanent              boolean
---@field public title                  string
---@field public height                 ?number
---@field public width                  ?number
---@field public present                fun(key: string, data: table, entry: era.view.result_tree.IEntry): yoz.ux.treeview.INodeData
---@field public node_sorter            era.m.picker.composer.tree.INodeSorter
---
---@field public keymaps_common         ?stl.t.IKeymap[]
---@field public keymaps_finder         ?stl.t.IKeymap[]
---@field public keymaps_preview        ?stl.t.IKeymap[]
---@field public keymaps_result         ?stl.t.IKeymap[]
---
---@field public flag_foldempty         stl.c.Observable
---@field public flag_fuzzy             stl.c.Observable
---@field public flag_regex             stl.c.Observable
---@field public flag_case_sensitive    stl.c.Observable
---@field public flag_selected          stl.c.Observable
---@field public flag_viewtype          stl.c.Observable
---@field public flags_append           era.m.picker.result.IFlagItemRaw[]|nil
---@field public flags_prepend          era.m.picker.result.IFlagItemRaw[]|nil
---
---@field public search_pattern         stl.c.Observable
---@field public search_pattern_history ?stl.c.History
---
---@field public render_preview         ?era.m.picker.preview.IDraw
---
---@field public on_attached            ?era.m.picker.composer.tree.IOnAttached
---@field public on_closed              ?era.m.picker.composer.tree.IOnClosed
---@field public on_confirm             ?era.m.picker.composer.tree.IOnConfirm
---@field public on_disposed            ?era.m.picker.composer.tree.IOnDisposed
---@field public on_enter               ?era.m.picker.composer.tree.IOnEnter
---@field public on_focused             ?era.m.picker.composer.tree.IOnFocused
---@field public on_hidden              ?era.m.picker.composer.tree.IOnHidden
---@field public on_refresh             ?era.m.picker.composer.tree.IOnRefresh

---@class era.m.picker.TreeComposer
---@field public uuid                   string
---@field public fullname               string
---@field public title                  string
---
---@field public finder                 era.m.picker.Finder
---@field public result                 era.m.picker.Result
---@field public preview                era.m.picker.Preview
---
---@field public flag_foldempty         stl.c.Observable
---@field public flag_fuzzy             stl.c.Observable
---@field public flag_regex             stl.c.Observable
---@field public flag_case_sensitive    stl.c.Observable
---@field public flag_selected          stl.c.Observable
---@field public flag_viewtype          stl.c.Observable
---
---@field protected _disposed           boolean
---@field protected _node_sorter        era.m.picker.composer.tree.INodeSorter
---@field protected _tree               era.view.ResultSource
---@field protected _composer           era.m.picker.BasicComposer
---@field protected _plainfile          era.view.Plainfile
---@field protected _matched_input      string|nil
---@field protected _scheduler_match    stl.c.Scheduler|nil
---@field protected _treeview           era.view.ResultTree
---
---@field protected _uuid_root          string|nil
---@field protected _uuid_current       string|nil
---@field protected _uuids_order        era.view.result_tree.Orders
---
---@field protected _on_attached        era.m.picker.composer.tree.IOnAttached
---@field protected _on_confirm         era.m.picker.composer.tree.IOnConfirm
---@field protected _on_disposed        era.m.picker.composer.tree.IOnDisposed
---@field protected _on_enter           era.m.picker.composer.tree.IOnEnter|nil
---@field protected _observer_unsubs    stl.c.IUnsubscribable[]|nil
local M = {}
M.__index = M

---@param props                         era.m.picker.ITreeComposerProps
---@return era.m.picker.TreeComposer
function M.new(props)
  local name = props.name ---@type string
  local fullname = string.format("%s -> %s", name, __module_name__) ---@type string
  local picker_uuid = props.uuid or yoz.fn.uuid() ---@type string
  local permanent = props.permanent ---@type boolean
  local title = props.title ---@type string
  local height = props.height ---@type number|nil
  local width = props.width ---@type number|nil
  local node_sorter = props.node_sorter ---@type era.m.picker.composer.tree.INodeSorter

  local o_search_pattern = props.search_pattern ---@type stl.c.Observable
  local search_pattern_history = props.search_pattern_history ---@type stl.c.History|nil

  local keymaps_common = props.keymaps_common ---@type stl.t.IKeymap[]|nil
  local keymaps_finder = props.keymaps_finder ---@type stl.t.IKeymap[]|nil
  local keymaps_preview = props.keymaps_preview ---@type stl.t.IKeymap[]|nil
  local keymaps_result = props.keymaps_result ---@type stl.t.IKeymap[]|nil

  local o_flag_fuzzy = props.flag_fuzzy ---@type stl.c.Observable
  local o_flag_regex = props.flag_regex ---@type stl.c.Observable
  local o_flag_foldempty = props.flag_foldempty ---@type stl.c.Observable
  local o_flag_case_sensitive = props.flag_case_sensitive ---@type stl.c.Observable
  local o_flag_selected = props.flag_selected ---@type stl.c.Observable
  local o_flag_viewtype = props.flag_viewtype ---@type stl.c.Observable

  local flags_append = props.flags_append ---@type era.m.picker.result.IFlagItemRaw[]|nil
  local flags_prepend = props.flags_prepend ---@type era.m.picker.result.IFlagItemRaw[]|nil

  local render_preview = props.render_preview ---@type era.m.picker.preview.IDraw|nil

  local on_attached = props.on_attached or stl.fn.noop ---@type era.m.picker.composer.tree.IOnAttached
  local on_closed = props.on_closed or stl.fn.noop ---@type era.m.picker.composer.tree.IOnClosed
  local on_confirm = props.on_confirm or stl.fn.noop ---@type era.m.picker.composer.tree.IOnConfirm
  local on_disposed = props.on_disposed or stl.fn.noop ---@type era.m.picker.composer.tree.IOnDisposed
  local on_enter = props.on_enter ---@type era.m.picker.composer.tree.IOnEnter|nil
  local on_focused = props.on_focused or stl.fn.noop ---@type era.m.picker.composer.tree.IOnFocused
  local on_hidden = props.on_hidden or stl.fn.noop ---@type era.m.picker.composer.tree.IOnHidden
  local on_refresh = props.on_refresh or stl.fn.noop ---@type era.m.picker.composer.tree.IOnRefresh

  local tree = require("era.view.result_source").new("__virtual_root__")

  local self = setmetatable({}, M)

  ---@type era.view.Plainfile
  local plainfile = era.view.Plainfile.new({
    name = fullname,
  })

  ---@type era.view.ResultTree
  local treeview = require("era.view.result_tree").new({
    name = fullname,
    tree = tree,
    present = props.present,
  })

  local retriever = treeview

  ---@return nil
  local function match()
    local input = o_search_pattern:snapshot() ---@type string
    self:__match__(input)
    self:mark_result_dirty()
  end

  local scheduler_match = stl.c.Scheduler.new({
    name = string.format("%s#match", fullname),
    mode = "debounce",
    delay = 64,
    timeout = 0,
    silent = stl.fn.falsy,
    value = stl.c.Observable.from_value(true),
    task = match,
  })

  local flags = {} ---@type era.m.picker.result.IFlagItemRaw[]
  do
    if flags_prepend ~= nil then
      for _, flag in ipairs(flags_prepend) do
        flags[#flags + 1] = {
          key = flag.key,
          desc = string.format("%s: %s", name, flag.desc),
          callback = flag.callback,
          snapshot = flag.snapshot,
        }
      end
    end
    flags[#flags + 1] = {
      key = stl.e.ToggleKeyEnum.SELECTED,
      desc = string.format("%s: selected only", name),
      callback = function()
        local enabled = o_flag_selected:snapshot() ---@type boolean
        o_flag_selected:next(not enabled)
      end,
      snapshot = function()
        local enabled = o_flag_selected:snapshot() ---@type boolean
        return stl.icon.symbols.flag_selected, enabled and "picker_flag_orange" or "picker_flag_grey"
      end,
    }
    flags[#flags + 1] = {
      key = stl.e.ToggleKeyEnum.VIEWTYPE,
      desc = string.format("%s: viewtype", name),
      callback = function()
        local viewtype = o_flag_viewtype:snapshot() ---@type era.view.result_tree.Viewtype
        local next_viewtype = viewtype == "tree" and "list" or "tree" ---@type era.view.result_tree.Viewtype
        o_flag_viewtype:next(next_viewtype)
      end,
      snapshot = function()
        local viewtype = o_flag_viewtype:snapshot() ---@type era.view.result_tree.Viewtype
        if viewtype == "tree" then
          return stl.icon.symbols.flag_tree, "picker_flag_aqua"
        end
        if viewtype == "list" then
          return stl.icon.symbols.flag_list, "picker_flag_aqua"
        end

        local message = string.format("[%s#%s] Unknown viewtype: %s", __module_name__, name, viewtype)
        error(message)
      end,
    }
    flags[#flags + 1] = {
      key = stl.e.ToggleKeyEnum.FOLDEMPTY,
      desc = string.format("%s: compact directory paths", name),
      disabled = function()
        local viewtype = o_flag_viewtype:snapshot() ---@type era.view.result_tree.Viewtype
        return viewtype ~= "tree"
      end,
      callback = function()
        local enabled = o_flag_foldempty:snapshot() ---@type boolean
        o_flag_foldempty:next(not enabled)
        self._composer:mark_result_dirty()
      end,
      snapshot = function()
        local enabled = o_flag_foldempty:snapshot() ---@type boolean
        return stl.icon.symbols.flag_fold_empty_path, enabled and "picker_flag_blue" or "picker_flag_grey"
      end,
    }
    flags[#flags + 1] = {
      key = stl.e.ToggleKeyEnum.FUZZY,
      desc = string.format("%s: fuzzy", name),
      callback = function()
        local enabled = o_flag_fuzzy:snapshot() ---@type boolean
        o_flag_fuzzy:next(not enabled)
      end,
      snapshot = function()
        local enabled = o_flag_fuzzy:snapshot() ---@type boolean
        return stl.icon.symbols.flag_fuzzy, enabled and "picker_flag_blue" or "picker_flag_grey"
      end,
    }
    flags[#flags + 1] = {
      key = stl.e.ToggleKeyEnum.CASE_SENSITIVE,
      desc = string.format("%s: sensitive", name),
      callback = function()
        local enabled = o_flag_case_sensitive:snapshot() ---@type boolean
        o_flag_case_sensitive:next(not enabled)
      end,
      snapshot = function()
        local enabled = o_flag_case_sensitive:snapshot() ---@type boolean
        return stl.icon.symbols.flag_case_sensitive, enabled and "picker_flag_blue" or "picker_flag_grey"
      end,
    }
    flags[#flags + 1] = {
      key = stl.e.ToggleKeyEnum.REGEX,
      desc = string.format("%s: regex", name),
      callback = function()
        local enabled = o_flag_regex:snapshot() ---@type boolean
        o_flag_regex:next(not enabled)
      end,
      snapshot = function()
        local enabled = o_flag_regex:snapshot() ---@type boolean
        return stl.icon.symbols.flag_regex, enabled and "picker_flag_blue" or "picker_flag_grey"
      end,
    }
    if flags_append ~= nil then
      for _, flag in ipairs(flags_append) do
        flags[#flags + 1] = {
          key = flag.key,
          desc = string.format("%s: %s", name, flag.desc),
          callback = flag.callback,
          snapshot = flag.snapshot,
        }
      end
    end
  end

  ---@type era.m.picker.composer.tree.actions
  local actions = {
    attach_node = function()
      local frame = treeview:frame()
      if frame == nil then
        return
      end
      local nodeuuid = self:__retrieve_nodeuuid__(frame) ---@type string|nil
      if nodeuuid ~= nil then
        local nodestate = treeview:retrieve(nodeuuid, frame) ---@type era.view.result_tree.IEntry|nil
        if nodestate == nil then
          return
        end

        if nodestate.nodetype == "container" then
          self._uuid_root = nodeuuid ---@type string
          self:mark_result_dirty()
          on_attached(self, nodeuuid)
          return
        end

        local leafuuid = nodestate.nodetype == "location" and nodestate.leafuuid or nodeuuid ---@type string
        if not frame:source():id(leafuuid) then
          return
        end

        self._uuid_root = leafuuid ---@type string
        self:mark_result_dirty()
        on_attached(self, leafuuid)
      end
    end,
    attach_parent = function()
      local frame = treeview:frame()
      local parentuuid = treeview:parent_key(treeview:root_key(frame), frame)
      if parentuuid ~= nil then
        self._uuid_root = parentuuid ---@type string
        self:mark_result_dirty()

        on_attached(self, parentuuid)
      end
    end,
    goto_lnum_lastchild = function()
      local nodeuuid, lnum = self:__retrieve_nodeuuid__() ---@type string|nil, integer
      if nodeuuid ~= nil then
        local lnum_lastchild = retriever:retrieve_lastchild_lnum(lnum) ---@type integer|nil
        if lnum_lastchild ~= nil then
          self._composer.result:set_lnum_current(lnum_lastchild)
        end
      end
    end,
    goto_lnum_parent = function()
      local nodeuuid, lnum = self:__retrieve_nodeuuid__() ---@type string|nil, integer
      local lnum_parent = self:__retrieve_lnum_parent__(nodeuuid) ---@type integer|nil
      if lnum_parent ~= nil then
        if lnum == lnum_parent then
          lnum_parent = lnum_parent > 1 and lnum_parent - 1 or lnum_parent ---@type integer
        end
        self._composer.result:set_lnum_current(lnum_parent)
      end
    end,
    mark_node_invisible = function()
      treeview:range_action(function(frame, first, last)
        local search_pattern = o_search_pattern:snapshot() ---@type string
        treeview:mark_rows_invisible(frame, first, last, search_pattern ~= "")
        self._composer:mark_result_dirty()
      end)
    end,
    mark_subroot_invisible = function()
      treeview:range_action(function(frame, first, last)
        treeview:mark_rows_invisible(frame, first, last)
        self._composer:mark_result_dirty()
      end)
    end,
    open_node = function()
      local nodeuuid = self:__retrieve_nodeuuid__() ---@type string|nil
      if nodeuuid ~= nil then
        self:__advance_node__(nodeuuid, true)
      end
    end,
    advance_node = function()
      local nodeuuid = self:__retrieve_nodeuuid__() ---@type string|nil
      if nodeuuid ~= nil then
        self:__advance_node__(nodeuuid, false)
      end
    end,
    collapse_node = function()
      self:__collapse_node__(false)
    end,
    collapse_node_recursively = function()
      self:__collapse_node__(true)
    end,
    expand_node_recursively = function()
      local nodeuuid = self:__retrieve_nodeuuid__() ---@type string|nil
      local nodestate = nodeuuid and treeview:retrieve(nodeuuid) ---@type era.view.result_tree.IEntry|nil
      if nodestate and not treeview:is_list() and nodestate.nodetype == "container" then
        treeview:collapse(nodestate.key, "expand", true)
        self._composer:mark_result_dirty()
      end
    end,
    toggle_node = function()
      local nodeuuid = self:__retrieve_nodeuuid__() ---@type string|nil
      if nodeuuid ~= nil then
        self:__toggle_node__(nodeuuid, false)
      end
    end,
    toggle_selection = function()
      treeview:toggle_selection()
    end,
  }

  -- A query typed ahead of a key, faster than the match debounce, decides what the key does: the input takes in the
  -- query, which reaches the match scheduler only on a later tick, and a match for it runs at once. The key waits for
  -- the result to show it in place rather than later, since an action restores the mode it runs in. Keys typed after
  -- it do not change a deferred action.
  ---@return nil
  local function settle()
    if self._disposed then
      return
    end
    self._composer.finder:sync()
    local matched = self._matched_input ---@type string|nil
    if scheduler_match:pending() or matched and matched ~= o_search_pattern:snapshot() then
      scheduler_match:cancel()
      match()
      local drawn = self._composer.result:draw_now() ---@type stl.c.Future
      vim.wait(1000, function()
        return drawn:is_done()
      end, 1)
    end
  end

  for key, action in pairs(actions) do
    if key == "toggle_selection" then
      actions[key] = function()
        settle()
        if not self._disposed then
          action()
        end
      end
    else
      -- A deferred action checks again: an action deferred before it may have submitted a new change.
      local function gated()
        if self._disposed then
          return
        end
        if treeview:after_selection(gated) or treeview:after_collapse(gated) then
          return
        end
        action()
      end
      actions[key] = function()
        settle()
        gated()
      end
    end
  end

  ---@type stl.t.IKeymap[]
  local preset_keymaps_common = {}

  ---@type stl.t.IKeymap[]
  local preset_keymaps_finder = {
    {
      modes = { "n", "x" },
      key = ".",
      desc = "tree: change root",
      callback = actions.attach_node,
    },
    {
      modes = { "n", "x" },
      key = "<Backspace>",
      desc = "tree: change root to parent",
      callback = actions.attach_parent,
    },
    {
      modes = { "i", "n", "x" },
      key = "<Enter>",
      desc = "tree: open",
      callback = actions.open_node,
    },
    {
      modes = { "i", "n", "x" },
      key = "<C-h>",
      desc = "tree: collapse or parent",
      callback = actions.collapse_node,
    },
    {
      modes = { "i", "n", "x" },
      key = "<C-l>",
      desc = "tree: expand or open",
      callback = actions.advance_node,
    },
    {
      modes = { "i", "n", "x" },
      key = "<Tab>",
      desc = "tree: toggle selection",
      callback = actions.toggle_selection,
    },
    {
      modes = { "n", "x" },
      key = "<leader>D",
      desc = "tree: mark the subroot invisible",
      callback = actions.mark_subroot_invisible,
    },
    {
      modes = { "n", "x" },
      key = "<leader>dd",
      desc = "tree: mark the node invisible",
      callback = actions.mark_node_invisible,
    },
    {
      modes = { "n", "x" },
      key = "[i",
      desc = "tree: goto the parent line",
      callback = actions.goto_lnum_parent,
    },
    {
      modes = { "n", "x" },
      key = "]i",
      desc = "tree: goto the lastchild line",
      callback = actions.goto_lnum_lastchild,
    },
    {
      modes = { "n" },
      key = "zh",
      desc = "tree: collapse recursively",
      callback = actions.collapse_node_recursively,
    },
    {
      modes = { "n" },
      key = "zl",
      desc = "tree: expand recursively",
      callback = actions.expand_node_recursively,
    },
  }

  ---@type stl.t.IKeymap[]
  local preset_keymaps_result = {
    {
      modes = { "n", "x" },
      key = ".",
      desc = "tree: change root",
      callback = actions.attach_node,
    },
    {
      modes = { "n", "x" },
      key = "<Backspace>",
      desc = "tree: change root to parent",
      callback = actions.attach_parent,
    },
    {
      modes = { "n", "x" },
      key = "<Enter>",
      aliases = { "w" },
      desc = "tree: open",
      callback = actions.open_node,
    },
    {
      modes = { "n", "x" },
      key = "<Right>",
      aliases = { "<C-l>" },
      desc = "tree: expand or open",
      callback = actions.advance_node,
    },
    {
      modes = { "n", "x" },
      key = "<Left>",
      aliases = { "<C-h>" },
      desc = "tree: collapse or parent",
      callback = actions.collapse_node,
    },
    {
      modes = { "n", "x" },
      key = "c",
      desc = "tree: noop",
      callback = stl.fn.noop,
    },
    {
      modes = { "n" },
      key = "l",
      desc = "tree: expand or open",
      callback = actions.advance_node,
    },
    {
      modes = { "n" },
      key = "h",
      desc = "tree: collapse or parent",
      callback = actions.collapse_node,
    },
    {
      modes = { "n", "x" },
      key = "<2-LeftMouse>",
      desc = "tree: toggle",
      callback = function()
        local result_winnr = self._composer.result:get_winnr() ---@type integer|nil
        if result_winnr ~= nil and vim.api.nvim_win_is_valid(result_winnr) then
          local cursor = vim.fn.getmousepos()
          if cursor.winid == result_winnr then
            actions.toggle_node()
          end
        end
      end,
    },
    {
      modes = { "n", "x" },
      key = "<Tab>",
      desc = "tree: toggle selection",
      callback = actions.toggle_selection,
    },
    {
      modes = { "n", "x" },
      key = "<leader>D",
      desc = "tree: mark the subroot invisible",
      callback = actions.mark_subroot_invisible,
    },
    {
      modes = { "n", "x" },
      key = "<leader>dd",
      desc = "tree: mark the node invisible",
      callback = actions.mark_node_invisible,
    },
    {
      modes = { "n", "x" },
      key = "[i",
      desc = "tree: goto the parent line",
      callback = actions.goto_lnum_parent,
    },
    {
      modes = { "n", "x" },
      key = "]i",
      desc = "tree: goto the lastchild line",
      callback = actions.goto_lnum_lastchild,
    },
    {
      modes = { "n" },
      key = "zh",
      desc = "tree: collapse recursively",
      callback = actions.collapse_node_recursively,
    },
    {
      modes = { "n" },
      key = "zl",
      desc = "tree: expand recursively",
      callback = actions.expand_node_recursively,
    },
  }

  local composer = era.m.picker.BasicComposer.new({
    uuid = picker_uuid,
    name = fullname,
    permanent = permanent,

    flags = flags,
    height = height,
    width = width,

    keymaps_common = keymaps_common and vim.list_extend(preset_keymaps_common, keymaps_common) or preset_keymaps_common,
    keymaps_finder = keymaps_finder and vim.list_extend(preset_keymaps_finder, keymaps_finder) or preset_keymaps_finder,
    keymaps_result = keymaps_result and vim.list_extend(preset_keymaps_result, keymaps_result) or preset_keymaps_result,
    keymaps_preview = keymaps_preview,

    search_pattern = o_search_pattern,
    search_pattern_history = search_pattern_history,
    settle = settle,
    finder_title = title,

    result_number = true,

    result_tree = treeview,
    ---@type era.m.picker.result.IDraw
    render_result = function()
      return treeview:publish({
        mode = o_flag_viewtype:snapshot(),
        rootuuid = self._uuid_root,
        orders = self._uuids_order,
        foldempty = o_flag_foldempty:snapshot(),
        only_matched = o_search_pattern:snapshot() ~= "",
        only_selected = o_flag_selected:snapshot(),
        list_text = "label",
      })
    end,

    ---@type era.m.picker.preview.IDraw|nil
    render_preview = render_preview,

    on_cancel = function()
      if on_confirm ~= nil then
        on_confirm(self, nil)
      end
    end,
    on_closed = function()
      on_closed(self)
    end,
    on_disposed = function()
      self:dispose()
    end,
    on_focused = function()
      on_focused(self)
    end,
    on_hidden = function()
      on_hidden(self)
    end,
    on_refresh = function(picker, force)
      on_refresh(self, force)

      picker:mark_preview_dirty()
      picker:mark_result_flags_dirty()
      picker:mark_result_dirty()
    end,
  })

  self.uuid = picker_uuid
  self.fullname = fullname

  self.finder = composer.finder
  self.result = composer.result
  self.preview = composer.preview

  self.flag_foldempty = o_flag_foldempty
  self.flag_fuzzy = o_flag_fuzzy
  self.flag_regex = o_flag_regex
  self.flag_case_sensitive = o_flag_case_sensitive
  self.flag_selected = o_flag_selected
  self.flag_viewtype = o_flag_viewtype

  self._disposed = false
  self._node_sorter = node_sorter
  self._tree = tree
  self._composer = composer
  self._plainfile = plainfile
  self._scheduler_match = scheduler_match
  self._treeview = treeview

  self._uuid_root = nil
  self._uuids_order = {}

  self._on_attached = on_attached
  self._on_confirm = on_confirm
  self._on_disposed = on_disposed
  self._on_enter = on_enter
  self._observer_unsubs = nil

  local observer_unsubs = {} ---@type stl.c.IUnsubscribable[]

  observer_unsubs[#observer_unsubs + 1] = stl.fn.observe({
    o_search_pattern,
    o_flag_foldempty,
    o_flag_fuzzy,
    o_flag_regex,
    o_flag_case_sensitive,
    o_flag_selected,
    o_flag_viewtype,
  }, function()
    composer:mark_result_flags_dirty()
  end, true)
  observer_unsubs[#observer_unsubs + 1] = stl.fn.observe({ o_flag_selected, o_flag_viewtype }, function()
    composer:mark_result_dirty()
  end, true)
  observer_unsubs[#observer_unsubs + 1] = stl.fn.observe(
    { o_search_pattern, o_flag_fuzzy, o_flag_regex, o_flag_case_sensitive },
    function()
      scheduler_match:schedule()
    end
  )
  observer_unsubs[#observer_unsubs + 1] = stl.fn.observe({ composer.result.lnum_current }, function()
    local lnum = composer.result.lnum_current:snapshot() ---@type integer
    local uuid = retriever:retrieve_uuid(lnum) ---@type string|nil
    if uuid ~= nil then
      self._uuid_current = uuid
    end
  end)
  self._observer_unsubs = observer_unsubs

  return self
end

---@return nil
function M:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  self._node_sorter = nil

  local fullname = self.fullname
  local on_dispose = self._on_disposed ---@type era.m.picker.composer.tree.IOnDisposed
  local composer = self._composer ---@type era.m.picker.BasicComposer
  local plainfile = self._plainfile ---@type era.view.Plainfile
  local scheduler_match = self._scheduler_match ---@type stl.c.Scheduler
  local treeview = self._treeview ---@type era.view.ResultTree
  local observer_unsubs = self._observer_unsubs ---@type stl.c.IUnsubscribable[]|nil
  self._observer_unsubs = nil

  local ok_unsubs = true ---@type boolean
  local error_unsubs = {} ---@type table[]
  if observer_unsubs ~= nil then
    for index, unsub in ipairs(observer_unsubs) do
      local ok, err = pcall(unsub.unsubscribe, unsub)
      if not ok then
        ok_unsubs = false
        error_unsubs[#error_unsubs + 1] = { index = index, error = err }
      end
    end
  end

  vim.schedule(function()
    local ok1, error1 = pcall(scheduler_match.dispose, scheduler_match)
    local ok2, error2 = pcall(treeview.dispose, treeview)
    local ok3, error3 = pcall(composer.dispose, composer)
    local ok4, error4 = pcall(plainfile.dispose, plainfile)
    local ok6, error6 = pcall(on_dispose)

    if not (ok1 and ok2 and ok3 and ok4 and ok6) then
      stl.reporter.error({
        from = fullname,
        subject = "dispose",
        message = "Failed to dispose",
        details = {
          error1 = not ok1 and error1 or nil,
          error2 = not ok2 and error2 or nil,
          error3 = not ok3 and error3 or nil,
          error4 = not ok4 and error4 or nil,
          error6 = not ok6 and error6 or nil,
          error_observers = not ok_unsubs and error_unsubs or nil,
        },
      })
    end
  end)

  self.finder = nil
  self.result = nil
  self.preview = nil

  self.flag_foldempty = nil
  self.flag_fuzzy = nil
  self.flag_regex = nil
  self.flag_case_sensitive = nil
  self.flag_selected = nil

  self._composer = nil
  self._plainfile = nil
  self._scheduler_match = nil
  self._treeview = nil

  self._uuid_root = nil
  self._uuids_order = nil

  self._on_attached = nil
  self._on_confirm = nil
  self._on_disposed = nil
  self._on_enter = nil
end

---@return boolean
function M:isdisposed()
  return self._disposed
end

---@param uuid                          string
---@return boolean
function M:isexistent(uuid)
  return self._tree:contains(uuid)
end

---@param parentuuid                    string
---@param uuid                          string
---@param data                          table
---@return era.m.picker.TreeComposer
function M:insert(parentuuid, uuid, data)
  self:__health__()
  self._treeview:invalidate()

  local tree = self._tree ---@type era.view.ResultSource
  if tree:contains(uuid) then
    if tree:parent(uuid) == parentuuid then
      tree:update(uuid, data)
      return self
    end
    if not tree:contains(parentuuid) then
      error(string.format("[%s] parent '%s' does not exist", self.fullname, parentuuid), 2)
    end
    local insertion_index = self:__resolve_insert_index__(parentuuid, data) ---@type integer
    tree:move(uuid, parentuuid, insertion_index)
    tree:update(uuid, data)
    return self
  end

  if not tree:contains(parentuuid) then
    error(string.format("[%s] parent '%s' does not exist", self.fullname, parentuuid), 2)
  end
  tree:insert(parentuuid, uuid, data, self:__resolve_insert_index__(parentuuid, data))
  return self
end

---@return boolean
function M:isfocused()
  return self._composer:isfocused()
end

---@return boolean
function M:isvisible()
  return self._composer:isvisible()
end

---@return nil
function M:close()
  self._composer:close()
end

---@return nil
function M:focus()
  self._composer:focus()
end

---@return nil
function M:hide()
  self._composer:hide()
end

---@return nil
function M:resize()
  self._composer:resize()
end

----------------------------------------------------------------------------------------------------

---@param rootuuid                      string
---@return era.m.picker.TreeComposer
function M:attach(rootuuid)
  self:__health__()
  if self._uuid_root == rootuuid then
    return self
  end

  if not self._tree:contains(rootuuid) then
    stl.reporter.error({
      from = __module_name__,
      subject = "attach",
      message = string.format("Cannot find node by the given uuid: %s", rootuuid),
    })
    return self
  end

  local treeview = self._treeview ---@type era.view.ResultTree

  self._uuid_root = rootuuid
  self._scheduler_match:schedule()

  self._on_attached(self, rootuuid)
  return self
end

---@return era.m.picker.TreeComposer
function M:mark_result_dirty()
  self:__health__()
  self._composer:mark_result_dirty()
  return self
end

---@return era.m.picker.TreeComposer
function M:mark_result_flags_dirty()
  self:__health__()
  self._composer:mark_result_flags_dirty()
  return self
end

----------------------------------------------------------------------------------------------------

---@protected
---@return boolean
function M:__has_selected_node__()
  self:__health__()
  return self._treeview:has_selected()
end

---@protected
---@param parentuuid                    string
---@param candidate                     table
---@return integer
function M:__resolve_insert_index__(parentuuid, candidate)
  local tree = self._tree ---@type era.view.ResultSource
  local children = tree:children(parentuuid) --[[@as string[] ]]
  local sorter = self._node_sorter ---@type era.m.picker.composer.tree.INodeSorter
  for index, childuuid in ipairs(children) do
    local child = tree:get(childuuid) --[[@as table]]
    if sorter(candidate, child) then
      return index
    end
  end
  return #children + 1
end

---@protected
---@return nil
function M:__health__()
  if self._disposed then
    local message = string.format("[%s#%s] already been disposed.", __module_name__, self.fullname) ---@type string
    error(message)
  end
end

---@protected
---@param input                         string
---@return nil
function M:__match__(input)
  local treeview = self._treeview ---@type era.view.ResultTree

  self._uuids_order = treeview:match({
    rootuuid = self._uuid_root,
    pattern = input,
    case_sensitive = self.flag_case_sensitive:snapshot(),
    fuzzy = self.flag_fuzzy:snapshot(),
    regex = self.flag_regex:snapshot(),
  })
  self._matched_input = input
end

---Moves one step forward from `nodeuuid`: a collapsed container expands, an expanded one enters through `on_enter`,
---and a leaf confirms. A List row ignores expansion, so a container there enters directly.
---@param nodeuuid                      string
---@param selected                      boolean Confirm the selection in place of a leaf while one exists.
---@return nil
function M:__advance_node__(nodeuuid, selected)
  local nodestate = self._treeview:retrieve(nodeuuid) ---@type era.view.result_tree.IEntry|nil
  if nodestate ~= nil and nodestate.nodetype == "container" then
    if nodestate.collapsed and not self._treeview:is_list() then
      self._treeview:collapse(nodeuuid, "expand", false)
      self._composer:mark_result_dirty()
    elseif self._on_enter ~= nil then
      self._on_enter(self, nodeuuid)
    end
    return
  end
  self:__resolve_confirmation__(nodeuuid, selected)
end

---Moves one step back from the cursor node.
---@param recursive                     boolean Collapse the whole subtree of the target.
---@return nil
function M:__collapse_node__(recursive)
  local nodeuuid, lnum = self:__retrieve_nodeuuid__() ---@type string|nil, integer
  if nodeuuid == nil then
    return
  end
  local lnum_parent = self._treeview:collapse_or_parent(nodeuuid, recursive) ---@type integer|nil
  self._composer:mark_result_dirty()
  self._composer.result:set_lnum_current(lnum_parent or lnum)
end

---@param nodeuuid                      string
---@param selected                      boolean Confirm the selection in place of the node while one exists.
---@return nil
function M:__resolve_confirmation__(nodeuuid, selected)
  local composer = self._composer ---@type era.m.picker.BasicComposer
  local treeview = self._treeview ---@type era.view.ResultTree

  if selected and self:__has_selected_node__() then
    local uuids = treeview:selected_keys(true)
    for _, uuid in ipairs(uuids) do
      treeview:set_selected(uuid, false)
    end

    if #uuids > 0 then
      composer:mark_result_dirty()
      composer:close()
      self._on_confirm(self, uuids)
      return
    end
  end

  composer:mark_result_dirty()
  composer:close()
  self._on_confirm(self, { nodeuuid })
end

---@param frame                         ?yoz.ux.treeview.Frame
---@return string|nil
---@return integer
function M:__retrieve_nodeuuid__(frame)
  local lnum = self.result.lnum_current:snapshot() ---@type integer
  if lnum < 1 then
    return nil, lnum
  end

  local nodeuuid = self._treeview:retrieve_uuid(lnum, frame) ---@type string|nil
  return nodeuuid, lnum
end

---@param nodeuuid                      string|nil
---@return integer|nil
---@return string|nil
function M:__retrieve_lnum_parent__(nodeuuid)
  return self._treeview:retrieve_parent(nodeuuid)
end

---@param nodeuuid                      string
---@param open                          boolean
---@return nil
function M:__toggle_node__(nodeuuid, open)
  local treeview = self._treeview
  local frame = treeview:frame()
  if not frame then
    return
  end
  local nodestate = treeview:retrieve(nodeuuid, frame) ---@type era.view.result_tree.IEntry|nil
  if nodestate == nil then
    error(string.format("Cannot retrieve nodestate by the given uuid(%s)", nodeuuid))
  end

  local treeuuid = nodestate.nodetype == "location" and nodestate.leafuuid or nodeuuid ---@type string
  if not frame:source():id(treeuuid) then
    error(string.format("Cannot retrieve node by the given uuid(%s), nodetype(%s)", nodeuuid, nodestate.nodetype))
  end

  local composer = self._composer ---@type era.m.picker.BasicComposer
  if nodestate.nodetype == "container" then
    treeview:collapse(treeuuid, "toggle", false, frame)
    composer:mark_result_dirty()
    return
  end

  if nodestate.nodetype == "leaf" and nodestate.locations and #nodestate.locations > 0 then
    treeview:collapse(treeuuid, "toggle", false, frame)
    composer:mark_result_dirty()
    return
  end

  if not open then
    return
  end

  composer:close()
  self._on_confirm(self, { nodeuuid })
end

return M
