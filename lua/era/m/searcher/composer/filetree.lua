---@diagnostic disable: invisible
---@diagnostic disable-next-line: unused-local
local __module_name__ = "era.m.searcher.composer.filetree" ---@type string

local SEARCH_INDICATOR_DELAY_NS = 120 * 1e6 ---@type integer

---@alias era.m.searcher.composer.filetree.IOnAttached
---| fun(self: era.m.searcher.FiletreeComposer, rootpath: string): nil

---@alias era.m.searcher.composer.filetree.IOnClosed
---| fun(self: era.m.searcher.FiletreeComposer): nil

---@alias era.m.searcher.composer.filetree.IOnConfirm
---| fun(self: era.m.searcher.FiletreeComposer, selected_filepaths: string[]|nil): nil

---@alias era.m.searcher.composer.filetree.IOnDisposed
---| fun(): nil

---@alias era.m.searcher.composer.filetree.IOnFocused
---| fun(self: era.m.searcher.FiletreeComposer): nil

---@alias era.m.searcher.composer.filetree.IOnHidden
---| fun(self: era.m.searcher.FiletreeComposer): nil
---
---@alias era.m.searcher.composer.filetree.IOnRefresh
---| fun(self: era.m.searcher.FiletreeComposer, force: boolean): nil

---@class era.m.searcher.composer.filetree.ISearchInputs
---@field public excludes               string[]
---@field public flag_case_sensitive    boolean
---@field public flag_exclude           boolean
---@field public flag_gitignore         boolean
---@field public flag_limit_matches     boolean
---@field public flag_regex             boolean
---@field public flag_replace           boolean
---@field public includes               string[]
---@field public max_filesize           string
---@field public max_matches            integer
---@field public replace_pattern        string
---@field public rootpath               string
---@field public search_pattern         string

---@class era.m.searcher.composer.filetree.ISearchRequestContext
---@field public inputs                 era.m.searcher.composer.filetree.ISearchInputs
---@field public rootpath               string
---@field public params                 era.m.searcher.view.filetree.ISearchParams

---@class era.m.searcher.composer.filetree.actions
---@field public add_node_to_ai         fun(): nil
---@field public add_subtree_to_ai      fun(): nil
---@field public attach_node            fun(): nil
---@field public attach_parent          fun(): nil
---@field public copy_node_filepath     fun(): nil
---@field public goto_lnum_lastchild    fun(): nil
---@field public goto_lnum_parent       fun(): nil
---@field public mark_node_invisible    fun(): nil
---@field public mark_subroot_invisible fun(): nil
---@field public open_node              fun(): nil
---@field public advance_node           fun(): nil
---@field public collapse_node          fun(): nil
---@field public collapse_node_recursively fun(): nil
---@field public expand_node_recursively fun(): nil
---@field public send_to_qflist         fun(): nil
---@field public show_node_info         fun(): nil
---@field public toggle_node            fun(): nil
---@field public toggle_selection       fun(): nil

----------------------------------------------------------------------------------------------------

---@class era.m.searcher.IFiletreeComposerProps
---@field public uuid                   ?string
---@field public name                   string
---@field public permanent              boolean
---@field public preview                ?boolean
---@field public title                  string
---@field public height                 ?number
---@field public width                  ?number
---
---@field public keymaps_common         ?stl.t.IKeymap[]
---@field public keymaps_finder         ?stl.t.IKeymap[]
---@field public keymaps_preview        ?stl.t.IKeymap[]
---@field public keymaps_replacer       ?stl.t.IKeymap[]
---@field public keymaps_result         ?stl.t.IKeymap[]
---
---@field public excludes               stl.c.Observable
---@field public flag_exclude           stl.c.Observable
---@field public flag_foldempty         stl.c.Observable
---@field public flag_gitignore         stl.c.Observable
---@field public flag_limit_matches     stl.c.Observable
---@field public flag_regex             stl.c.Observable
---@field public flag_replace           stl.c.Observable
---@field public flag_case_sensitive    stl.c.Observable
---@field public flag_selected          stl.c.Observable
---@field public flag_viewtype          stl.c.Observable
---@field public includes               stl.c.Observable
---@field public max_filesize           stl.c.Observable
---@field public max_matches            stl.c.Observable
---@field public replace_pattern        stl.c.Observable
---@field public rootpath               stl.c.Observable
---@field public search_pattern         stl.c.Observable
---
---@field public flags_append           era.m.searcher.result.IFlagItemRaw[]|nil
---@field public flags_prepend          era.m.searcher.result.IFlagItemRaw[]|nil
---
---@field public frecency               ?stl.c.Frecency
---
---@field public search_pattern_history ?stl.c.History
---@field public replace_pattern_history ?stl.c.History
---
---@field public on_attached            ?era.m.searcher.composer.filetree.IOnAttached
---@field public on_closed              ?era.m.searcher.composer.filetree.IOnClosed
---@field public on_confirm             ?era.m.searcher.composer.filetree.IOnConfirm
---@field public on_disposed            ?era.m.searcher.composer.filetree.IOnDisposed
---@field public on_focused             ?era.m.searcher.composer.filetree.IOnFocused
---@field public on_hidden              ?era.m.searcher.composer.filetree.IOnHidden
---@field public on_refresh             ?era.m.searcher.composer.filetree.IOnRefresh

---@class era.m.searcher.FiletreeComposer
---@field public uuid                   string
---@field public fullname               string
---@field public title                  string
---
---@field public finder                 era.m.searcher.Finder
---@field public result                 era.m.searcher.Result
---@field public preview                era.m.searcher.Preview
---
---@field public excludes               stl.c.Observable
---@field public flag_exclude           stl.c.Observable
---@field public flag_foldempty         stl.c.Observable
---@field public flag_gitignore         stl.c.Observable
---@field public flag_limit_matches     stl.c.Observable
---@field public flag_regex             stl.c.Observable
---@field public flag_replace           stl.c.Observable
---@field public flag_case_sensitive    stl.c.Observable
---@field public flag_selected          stl.c.Observable
---@field public includes               stl.c.Observable
---@field public max_filesize           stl.c.Observable
---@field public max_matches            stl.c.Observable
---@field public replace_pattern        stl.c.Observable
---@field public rootpath               stl.c.Observable
---@field public search_pattern         stl.c.Observable
---
---@field protected _disposed           boolean
---@field protected _filetree           era.view.ResultPaths
---@field protected _frecency           stl.c.Frecency|nil
---@field protected _composer           era.m.searcher.BasicComposer
---@field protected _plainfile          era.m.searcher.PlainfileView
---@field protected _file_search        era.m.searcher.FileSearch|nil
---@field protected _published_search_inputs era.m.searcher.composer.filetree.ISearchInputs|nil
---@field protected _published_search_limit_reached boolean
---@field protected _published_replace_error string|nil Why replacing cannot use the published search pattern.
---@field protected _unhide_on_publish boolean Whether the next published results bring back the rows hidden before.
---@field protected _search_indicator_hl_index integer|nil
---@field protected _search_indicator_started_at integer|nil
---@field protected _search_indicator_frame string|nil
---@field protected _search_indicator_title string|nil
---@field protected _search_schedule_pending boolean
---@field protected _scheduler_search   stl.c.Scheduler|nil
---@field protected _treeview           era.m.searcher.FiletreeView
---
---@field protected _last_preview_filepath string|nil
---@field protected _uuid_root          string|nil
---@field protected _uuid_current       string|nil
---@field protected _uuids_file         string[]
---@field protected _uuids_order        string[]
---
---@field protected _on_attached        era.m.searcher.composer.filetree.IOnAttached
---@field protected _on_confirm         era.m.searcher.composer.filetree.IOnConfirm|nil
---@field protected _on_disposed        era.m.searcher.composer.filetree.IOnDisposed
---@field protected _observer_unsubs    stl.c.IUnsubscribable[]|nil
local M = {}
M.__index = M

local SEARCH_INDICATOR_HIGHLIGHTS = {
  "m_pk_search_spinner_aqua",
  "m_pk_search_spinner_blue",
  "m_pk_search_spinner_purple",
  "m_pk_search_spinner_pink",
}

-- Scoring hashes each key, which a sort comparator would repeat at every comparison.
---@param frecency                      stl.c.Frecency
---@param uuids                         string[]
---@return table<string, number>
local function frecency_scores(frecency, uuids)
  local scores = {} ---@type table<string, number>
  for _, uuid in ipairs(uuids) do
    scores[uuid] = frecency:score(uuid)
  end
  return scores
end

-- The buffer that holds the file, when it is loaded.
---@param filepath                      string
---@return integer|nil
local function loaded_bufnr(filepath)
  local bufnr = stl.nvim.buf.locate_bufnr(filepath) ---@type integer|nil
  if bufnr ~= nil and vim.api.nvim_buf_is_loaded(bufnr) then
    return bufnr
  end
  return nil
end

-- Whether the file is as the search found it: the offsets of its listed matches index the text it had then.
---@param filematch                     ?era.m.searcher.view.filetree.IResolvedFileMatch
---@param filepath                      string OS path
---@return boolean
local function unchanged_since_search(filematch, filepath)
  local stat = vim.uv.fs_stat(filepath) ---@type uv.fs_stat.result|nil
  return filematch ~= nil
    and stat ~= nil
    and stat.size == filematch.size
    and stat.mtime.sec == filematch.mtime_sec
    and stat.mtime.nsec == filematch.mtime_nsec
end

-- A replacement that writes the file leaves its other listed matches where it moved them.
---@param filematch                     ?era.m.searcher.view.filetree.IResolvedFileMatch
---@param filepath                      string OS path
---@return nil
local function restamp(filematch, filepath)
  local stat = vim.uv.fs_stat(filepath) ---@type uv.fs_stat.result|nil
  if filematch ~= nil and stat ~= nil then
    filematch.size, filematch.mtime_sec, filematch.mtime_nsec = stat.size, stat.mtime.sec, stat.mtime.nsec
  end
end

---@param props                         era.m.searcher.IFiletreeComposerProps
---@return era.m.searcher.FiletreeComposer
function M.new(props)
  local name = props.name ---@type string
  local fullname = string.format("%s -> %s", name, __module_name__) ---@type string
  local searcher_uuid = props.uuid or yoz.fn.uuid() ---@type string
  local permanent = props.permanent ---@type boolean
  local preview = props.preview ~= false ---@type boolean
  local title = props.title ---@type string
  local height = props.height ---@type number|nil
  local width = props.width ---@type number|nil

  local o_excludes = props.excludes ---@type stl.c.Observable
  local o_flag_exclude = props.flag_exclude ---@type stl.c.Observable
  local o_flag_foldempty = props.flag_foldempty ---@type stl.c.Observable
  local o_flag_gitignore = props.flag_gitignore ---@type stl.c.Observable
  local o_flag_limit_matches = props.flag_limit_matches ---@type stl.c.Observable
  local o_flag_regex = props.flag_regex ---@type stl.c.Observable
  local o_flag_replace = props.flag_replace ---@type stl.c.Observable
  local o_flag_case_sensitive = props.flag_case_sensitive ---@type stl.c.Observable
  local o_flag_selected = props.flag_selected ---@type stl.c.Observable
  local o_flag_viewtype = props.flag_viewtype ---@type stl.c.Observable
  local o_includes = props.includes ---@type stl.c.Observable
  local o_max_filesize = props.max_filesize ---@type stl.c.Observable
  local o_max_matches = props.max_matches ---@type stl.c.Observable
  local o_replace_pattern = props.replace_pattern ---@type stl.c.Observable
  local o_rootpath = props.rootpath ---@type stl.c.Observable
  local o_search_pattern = props.search_pattern ---@type stl.c.Observable

  local search_pattern_history = props.search_pattern_history ---@type stl.c.History|nil
  local replace_pattern_history = props.replace_pattern_history ---@type stl.c.History|nil

  local keymaps_common = props.keymaps_common ---@type stl.t.IKeymap[]|nil
  local keymaps_finder = props.keymaps_finder ---@type stl.t.IKeymap[]|nil
  local keymaps_preview = props.keymaps_preview ---@type stl.t.IKeymap[]|nil
  local keymaps_replacer = props.keymaps_replacer ---@type stl.t.IKeymap[]|nil
  local keymaps_result = props.keymaps_result ---@type stl.t.IKeymap[]|nil

  local flags_append = props.flags_append ---@type era.m.searcher.result.IFlagItemRaw[]|nil
  local flags_prepend = props.flags_prepend ---@type era.m.searcher.result.IFlagItemRaw[]|nil

  local frecency = props.frecency ---@type stl.c.Frecency|nil

  local on_attached = props.on_attached or stl.fn.noop ---@type era.m.searcher.composer.filetree.IOnAttached
  local on_closed = props.on_closed or stl.fn.noop ---@type era.m.searcher.composer.filetree.IOnClosed
  local on_confirm = props.on_confirm ---@type era.m.searcher.composer.filetree.IOnConfirm|nil
  local on_disposed = props.on_disposed or stl.fn.noop ---@type era.m.searcher.composer.filetree.IOnDisposed
  local on_focused = props.on_focused or stl.fn.noop ---@type era.m.searcher.composer.filetree.IOnFocused
  local on_hidden = props.on_hidden or stl.fn.noop ---@type era.m.searcher.composer.filetree.IOnHidden
  local _on_refresh = props.on_refresh or stl.fn.noop ---@type era.m.searcher.composer.filetree.IOnRefresh

  local self = setmetatable({}, M)

  ---@type era.view.ResultPaths
  local filetree = require("era.view.result_paths").new()

  ---@type era.m.searcher.FiletreeView
  local treeview = era.m.searcher.FiletreeView.new({
    name = fullname,
    tree = filetree,
  })

  local retriever = treeview

  -- A hidden row keeps the offset it had when hidden, which a replacement since may have moved: the rows come back
  -- with the results of the search the refresh runs.
  ---@type era.m.searcher.composer.filetree.IOnRefresh
  local function on_refresh(_, force)
    self._unhide_on_publish = true
    _on_refresh(self, force)
  end

  ---@param filepath                    string
  ---@param locationstate               era.m.searcher.view.filetree.ILocationEntry
  ---@return dot.t.ILocation
  local function build_ai_location(filepath, locationstate)
    local start_lnum = type(locationstate.lnum) == "number" and math.floor(locationstate.lnum) or nil ---@type integer|nil
    local end_lnum = start_lnum ---@type integer|nil

    local start_col0 = type(locationstate.col) == "number" and math.floor(locationstate.col) or nil ---@type integer|nil
    local end_col0 = type(locationstate.col_end) == "number" and math.floor(locationstate.col_end) or nil ---@type integer|nil

    local highlights = locationstate.highlights ---@type stl.t.IHighlightInline[]|nil
    if highlights ~= nil then
      for _, highlight in ipairs(highlights) do
        if start_col0 == nil and type(highlight.coll) == "number" then
          start_col0 = math.floor(highlight.coll)
        end
        if type(highlight.colr) == "number" then
          local colr = math.floor(highlight.colr) ---@type integer
          end_col0 = end_col0 ~= nil and math.max(end_col0, colr) or colr
        end
        if start_col0 ~= nil and end_col0 ~= nil then
          break
        end
      end
    end

    local start_col = start_col0 ~= nil and (start_col0 + 1) or nil ---@type integer|nil
    local end_col = end_col0 ~= nil and end_col0 or nil ---@type integer|nil

    if start_col ~= nil then
      end_col = end_col ~= nil and math.max(end_col, start_col) or start_col
    elseif end_col ~= nil then
      start_col = end_col
    end

    return {
      filepath = filepath,
      start_lnum = start_lnum,
      start_col = start_col,
      end_lnum = end_lnum,
      end_col = end_col,
    }
  end

  ---@param target                      dot.t.ILocation[]
  ---@param data                        era.view.result_paths.IFile|nil
  ---@param nodestate                   era.m.searcher.view.filetree.IEntry|nil
  ---@param include_directory           boolean
  ---@return nil
  local function append_location_payload(target, data, nodestate, include_directory)
    if data == nil then
      return
    end

    local filepath = data.filepath ---@type string|nil
    local filetype = data.filetype ---@type string|nil
    if type(filepath) ~= "string" or #filepath == 0 then
      return
    end

    if nodestate ~= nil and nodestate.nodetype == "location" and filetype == "file" then
      ---@cast nodestate                    era.m.searcher.view.filetree.ILocationEntry
      target[#target + 1] = build_ai_location(filepath, nodestate)
      return
    end

    if filetype == "file" or (include_directory and filetype == "directory") then
      target[#target + 1] = { filepath = filepath }
    end
  end

  ---@type era.m.searcher.PlainfileView
  local plainfile = era.m.searcher.PlainfileView.new({
    name = fullname,
  })

  local scheduler_search = stl.c.Scheduler.new({
    name = string.format("%s#search", fullname),
    mode = "debounce",
    delay = 64,
    timeout = 0,
    silent = stl.fn.falsy,
    value = stl.c.Observable.from_value(true),
    task = function(_, context)
      local generation = context --[[@as integer]]
      if not self._disposed and self._file_search:is_current_generation(generation) then
        self:__submit_search__()
      end
    end,
  })

  local file_search = era.m.searcher.FileSearch.new({
    name = fullname,
    is_current = function(request)
      return self:__is_search_request_current__(request)
    end,
    start_job = function(request)
      return treeview:start_search(request.context.params)
    end,
    on_completed = function(request, result)
      self:__stop_search_indicator__()
      self:__publish_search__(request, result)
    end,
    on_running = function()
      self:__pulse_search_indicator__()
    end,
    on_error = function(phase, err, request)
      if phase ~= "progress" then
        self:__stop_search_indicator__()
      end
      stl.reporter.error({
        from = fullname,
        subject = "file_search",
        message = string.format("Search %s failure", phase),
        details = {
          error = err,
          request = request and request.context or nil,
        },
      })
    end,
  })

  local flags = {} ---@type era.m.searcher.result.IFlagItemRaw[]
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
    flags[#flags + 1] = {
      key = stl.e.ToggleKeyEnum.REPLACE,
      desc = string.format("%s: replace", name),
      callback = function()
        local enabled = o_flag_replace:snapshot() ---@type boolean
        o_flag_replace:next(not enabled)
      end,
      snapshot = function()
        local enabled = o_flag_replace:snapshot() ---@type boolean
        return stl.icon.symbols.flag_replace, enabled and "picker_flag_blue" or "picker_flag_grey"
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

  ---@type era.m.searcher.composer.filetree.actions
  local actions = {
    add_node_to_ai = function()
      treeview:range_action(function(frame, first, last)
        local locations = {} ---@type dot.t.ILocation[]
        for _, _, data, nodestate in treeview:iter_rows(frame, first, last) do
          append_location_payload(locations, data, nodestate, false)
        end
        era.fn.add_locations_to_ai(locations)
      end)
    end,
    add_subtree_to_ai = function()
      treeview:range_action(function(frame, first, last)
        local locations = {} ---@type dot.t.ILocation[]
        local lnum = first
        while lnum <= last do
          local _, _, data, nodestate = treeview:iter_rows(frame, lnum, lnum)()
          append_location_payload(locations, data, nodestate, true)
          if data and data.filetype == "directory" then
            lnum = frame:subtree_end(lnum) or lnum
          end
          lnum = lnum + 1
        end
        era.fn.add_locations_to_ai(locations)
      end)
    end,
    attach_node = function()
      local frame = treeview:frame()
      local nodeuuid = self:__retrieve_nodeuuid__(frame) ---@type string|nil
      if nodeuuid == nil then
        return
      end

      local nodestate = treeview:retrieve(nodeuuid, frame) ---@type era.m.searcher.view.filetree.IEntry|nil
      if nodestate == nil then
        return
      end

      local rootuuid = nodestate.nodetype == "location" and nodestate.leafuuid or nodeuuid
      local data = treeview:data(rootuuid, frame) ---@type era.view.result_paths.IFile|nil
      if data == nil then
        return
      end

      self._uuid_root = rootuuid
      self:mark_result_dirty()
      on_attached(self, data.filepath)
    end,
    attach_parent = function()
      local frame = treeview:frame()
      local parentuuid = treeview:parent_key(treeview:root_key(frame), frame)
      if parentuuid ~= nil then
        self._uuid_root = parentuuid ---@type string
        self:mark_result_dirty()

        local parentdata = treeview:data(parentuuid, frame) ---@type era.view.result_paths.IFile|nil
        if parentdata ~= nil then
          on_attached(self, parentdata.filepath)
        end
      end
    end,
    show_node_info = function()
      local data = self:__retrieve_filedata__() ---@type era.view.result_paths.IFile|nil
      if data == nil then
        return
      end
      require("era.m.filetree.jobs").show_info(data.filepath):catch(function(error)
        stl.reporter.error({ from = __module_name__, subject = "info", message = tostring(error) })
      end)
    end,
    copy_node_filepath = function()
      local data = self:__retrieve_filedata__() ---@type era.view.result_paths.IFile|nil
      if data == nil then
        return
      end

      local winnr_current = vim.api.nvim_get_current_win() ---@type integer
      local winnr_result = self._composer.result:get_winnr() ---@type integer|nil
      if winnr_result == nil or winnr_result < 1 or not vim.api.nvim_win_is_valid(winnr_result) then
        return
      end

      ---@return nil
      local function handle()
        era.fn.select_copy_filepath({ filepath = data.filepath, relative = "cursor", row = 1, col = 4 })
      end

      if winnr_current == winnr_result then
        handle()
      else
        vim.api.nvim_win_call(winnr_result, handle)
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
        plainfile:mark_dirty()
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
      if nodeuuid == nil then
        return
      end

      if on_confirm == nil then
        self:__open_node__(nodeuuid, true)
      else
        self:__resolve_confirmation__(nodeuuid, true)
      end
    end,
    advance_node = function()
      local nodeuuid = self:__retrieve_nodeuuid__() ---@type string|nil
      if nodeuuid ~= nil then
        self:__advance_node__(nodeuuid)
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
      local nodestate = nodeuuid and treeview:retrieve(nodeuuid) ---@type era.m.searcher.view.filetree.IEntry|nil
      if
        nodestate
        and not treeview:is_list()
        and (nodestate.nodetype == "container" or nodestate.locations and #nodestate.locations > 0)
      then
        treeview:collapse(nodestate.key, "expand", true)
        self._composer:mark_result_dirty()
      end
    end,
    replace_all = function()
      treeview:range_action(function(frame)
        if not self:__require_exhaustive_search_projection__("replace_all") then
          return
        end
        if not self:__require_replaceable_pattern__("replace_all") then
          return
        end

        local dirtied = false
        for _, key, data, entry in treeview:iter_rows(frame) do
          if data and entry and entry.nodetype == "leaf" then
            local target = vim.tbl_extend("force", entry, { key = key })
            dirtied = self:__replace_file__(data, target) or dirtied
          end
        end
        if dirtied then
          plainfile:mark_dirty()
          self:mark_result_dirty()
        end
      end)
    end,
    replace_in_node = function()
      treeview:range_action(function(frame, first, last)
        if not self:__require_current_search_projection__("replace_in_node") then
          return
        end
        if not self:__require_replaceable_pattern__("replace_in_node") then
          return
        end

        -- The active endpoint still decides location/file behavior in Visual mode.
        local row = vim.api.nvim_win_get_cursor(treeview.view.winnr)[1]
        local nodeuuid = treeview:retrieve_uuid(row, frame)
        if nodeuuid == nil then
          return
        end

        local nodestate = treeview:retrieve(nodeuuid, frame) ---@type era.m.searcher.view.filetree.IEntry|nil
        if nodestate == nil then
          return
        end

        local rootuuid = treeview:root_key(frame)
        local rootdata = rootuuid ~= nil and treeview:data(rootuuid, frame) or nil ---@type era.view.result_paths.IFile|nil
        if rootdata == nil then
          return
        end

        local flag_case_sensitive = o_flag_case_sensitive:snapshot() ---@type boolean
        local flag_regex = o_flag_regex:snapshot() ---@type boolean
        local search_pattern = o_search_pattern:snapshot() ---@type string
        local replace_pattern = o_replace_pattern:snapshot() ---@type string

        if nodestate.nodetype == "location" then
          ---@cast nodestate              era.m.searcher.view.filetree.ILocationEntry

          local leafdata = treeview:data(nodestate.leafuuid, frame) ---@type era.view.result_paths.IFile|nil
          if leafdata == nil then
            stl.reporter.error({
              from = self.fullname,
              subject = "replace_in_node",
              message = string.format("Cannot retrieve the leaf data by the given leafuuid (%s)", nodestate.leafuuid),
              details = {
                nodeuuid = nodeuuid,
                nodestate = nodestate,
                rootuuid = rootuuid,
                rootdata = rootdata,
              },
            })
            return
          end

          local leafnodestate = treeview:retrieve(nodestate.leafuuid, frame) ---@type era.m.searcher.view.filetree.IEntry|nil
          if leafnodestate == nil then
            stl.reporter.error({
              from = self.fullname,
              subject = "replace_in_node",
              message = string.format(
                "Cannot retrieve the leaf nodestate by the given leafuuid (%s)",
                nodestate.leafuuid
              ),
              details = {
                nodeuuid = nodeuuid,
                nodestate = nodestate,
                rootuuid = rootuuid,
                rootdata = rootdata,
              },
            })
            return
          end
          ---@cast leafnodestate          era.m.searcher.view.filetree.IEntry

          local filepath = yoz.canonical_path.to_os_path(leafdata.filepath) ---@type string
          if not unchanged_since_search(leafnodestate.filematch, filepath) then
            self:__warn_changed__("replace_in_node", leafdata.filepath)
            return
          end

          local bufnr = loaded_bufnr(leafdata.filepath) ---@type integer|nil
          if stl.nvim.buf.has_unsaved_changes(bufnr) then
            ---@cast bufnr                integer
            if self:__replace_unsaved__(bufnr, leafdata.filepath, leafnodestate, { nodestate }) then
              plainfile:mark_dirty()
              self:mark_result_dirty()
            end
            return
          end

          local offset_current = nodestate.match.preview.offset ---@type integer
          local offsets_remain = {} ---@type integer[]
          local locations = leafnodestate.locations ---@type era.m.searcher.view.filetree.ILocationEntry[]|nil

          if locations == nil then
            stl.reporter.error({
              from = self.fullname,
              subject = "replace_in_node",
              message = string.format("The leaf node (%s) has no locations", nodestate.leafuuid),
              details = {
                nodeuuid = nodeuuid,
                nodestate = nodestate,
                rootuuid = rootuuid,
                rootdata = rootdata,
              },
            })
            return
          end

          local L = #locations ---@type integer
          local st = 1 ---@type integer
          while st <= L and locations[st].locationuuid ~= nodestate.locationuuid do
            st = st + 1 ---@type integer
          end

          for i = st + 1, L, 1 do
            local location = locations[i] ---@type era.m.searcher.view.filetree.ILocationEntry
            if treeview:isvisible(location.locationuuid) then
              offsets_remain[#offsets_remain + 1] = location.match.preview.offset ---@type integer
            end
          end

          local advance_result, advance_error = yoz.replace.replace_file_by_matches_advance({
            filepath = filepath,
            search_pattern = search_pattern,
            replace_pattern = replace_pattern,
            flag_regex = flag_regex,
            flag_case_sensitive = flag_case_sensitive,
            match_offsets = { offset_current },
            remain_offsets = offsets_remain,
          })
          if advance_result == nil then
            if advance_error ~= nil then
              stl.reporter.error({
                from = self.fullname,
                subject = "replace_file_by_matches_advance",
                message = advance_error,
                details = {
                  nodeuuid = nodeuuid,
                  nodestate = nodestate,
                  rootuuid = rootuuid,
                  rootdata = rootdata,
                },
              })
            end
            return
          end

          local preview_locations = advance_result.locations ---@type yoz.t.IMatchLocation[]

          -- The other matches may share its line or follow it; searching the file again shows them as a new search
          -- would.
          local searched = {} ---@type table<integer, era.m.searcher.view.filetree.ISearchedItem>
          local request = self:__snapshot_search_request__() ---@type era.m.searcher.file_search.IRequest|nil
          if request ~= nil then
            ---@type era.m.searcher.composer.filetree.ISearchRequestContext
            local context = request.context
            local params = vim.deepcopy(context.params) ---@type era.m.searcher.view.filetree.ISearchParams
            params.specified_filepath = leafdata.filepath
            local result = treeview:search(params) ---@type era.m.searcher.view.filetree.ISearchResult|nil
            for _, item in ipairs(result and result.items or {}) do
              searched[item.preview.offset] = item
            end
          end

          local nt = 0 ---@type integer
          for i = 1, L, 1 do
            local location = locations[i] ---@type era.m.searcher.view.filetree.ILocationEntry
            if i ~= st and treeview:isvisible(location.locationuuid) then
              -- Published metadata stays immutable; the next import reads the producer.
              local producer = treeview.entries[location.locationuuid] --[[@as era.m.searcher.view.filetree.ILocationEntry]]
              local pl = nil ---@type yoz.t.IMatchLocation|nil
              if i > st then
                nt = nt + 1 ---@type integer
                pl = preview_locations[nt]
              end
              local offset = pl and pl.offset or producer.match.preview.offset ---@type integer
              local item = searched[offset] ---@type era.m.searcher.view.filetree.ISearchedItem|nil
              if item ~= nil then
                producer.lnum, producer.col, producer.text = item.lnum, item.col, item.text
                producer.highlights, producer.match = item.highlights, item
              elseif pl ~= nil then
                local preview = producer.match.preview
                preview.offset = pl.offset
                preview.lnum = pl.lnum
                preview.col = pl.col
              end
            end
          end

          plainfile:mark_dirty()
          treeview:remove_location(leafnodestate, nodestate.locationuuid)
          restamp(treeview.entries[nodestate.leafuuid].filematch, filepath)
          if bufnr ~= nil then
            vim.cmd.checktime(bufnr)
          end
          self:mark_result_dirty()
          return
        end

        local data = treeview:data(nodeuuid, frame) ---@type era.view.result_paths.IFile|nil
        if data == nil then
          stl.reporter.error({
            from = self.fullname,
            subject = "replace_in_node",
            message = string.format("Cannot retrieve file data by the given nodeuuid (%s)", nodeuuid),
            details = {
              nodeuuid = nodeuuid,
              nodestate = nodestate,
              rootuuid = rootuuid,
              rootdata = rootdata,
            },
          })
          return
        end

        if nodestate.nodetype == "leaf" then
          ---@cast nodestate              era.m.searcher.view.filetree.IEntry

          local dirtied = self:__replace_file__(data, nodestate) ---@type boolean
          if dirtied then
            plainfile:mark_dirty()
            self:mark_result_dirty()
          end
          return
        end

        do
          local dirtied = false ---@type boolean
          for _, key, leafdata, entry in treeview:iter_rows(frame, first, last) do
            if leafdata and entry and entry.nodetype == "leaf" then
              local target = vim.tbl_extend("force", entry, { key = key })
              dirtied = self:__replace_file__(leafdata, target) or dirtied
            end
          end

          if dirtied then
            plainfile:mark_dirty()
            self:mark_result_dirty()
          end
          return
        end
      end)
    end,
    send_to_qflist = function()
      treeview:range_action(function(frame)
        local cwd = yoz.canonical_path.get_cwd() ---@type string
        local quickfix_items = {} ---@type dot.state.qflist.IItem[]
        for _, _, data, entry in treeview:iter_rows(frame) do
          if data and data.filetype == "file" and entry and entry.nodetype == "leaf" then
            local filepath = data.filepath ---@type string
            local relative_filepath = yoz.canonical_path.relative(cwd, filepath, false) ---@type string

            local locations = entry.locations
            if locations == nil or #locations < 1 then
              table.insert(quickfix_items, {
                filename = relative_filepath,
                lnum = 1,
                col = 0,
              })
            else
              for _, location in ipairs(locations) do
                table.insert(quickfix_items, {
                  filename = relative_filepath,
                  lnum = location.lnum,
                  col = location.col or 0,
                  text = location.text,
                })
              end
            end
          end
        end
        if #quickfix_items > 0 then
          self._composer:close()
          dot.state.qflist.push(quickfix_items)
          dot.state.qflist.open_qflist()
        end
      end)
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

  for key, action in pairs(actions) do
    if key ~= "toggle_selection" then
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
      actions[key] = gated
    end
  end

  ---@type stl.t.IKeymap[]
  local preset_keymaps_common = {
    {
      modes = { "i", "n", "x" },
      key = "<C-q>",
      desc = "searcher: send to qflist",
      callback = actions.send_to_qflist,
    },
  }

  ---@type stl.t.IKeymap[]
  local preset_keymaps_finder = {
    {
      modes = { "n", "x" },
      key = "<C-a><cr>",
      aliases = { "<D-cr>", "<M-cr>" },
      desc = "searcher: replace all files",
      callback = actions.replace_all,
    },
    {
      modes = { "n", "x" },
      key = "<leader><cr>",
      desc = "search: replace file",
      callback = actions.replace_in_node,
    },
    {
      modes = { "n", "x" },
      key = ".",
      desc = "searcher: change root",
      callback = actions.attach_node,
    },
    {
      modes = { "n", "x" },
      key = "<Backspace>",
      desc = "searcher: change root to parent",
      callback = actions.attach_parent,
    },
    {
      modes = { "i", "n", "x" },
      key = "<Enter>",
      desc = "searcher: open",
      callback = actions.open_node,
    },
    {
      modes = { "i", "n", "x" },
      key = "<C-h>",
      desc = "searcher: collapse or parent",
      callback = actions.collapse_node,
    },
    {
      modes = { "i", "n", "x" },
      key = "<C-l>",
      desc = "searcher: expand or open",
      callback = actions.advance_node,
    },
    {
      modes = { "n", "x" },
      key = "<Tab>",
      desc = "searcher: toggle selection",
      callback = actions.toggle_selection,
    },
    {
      modes = { "n", "x" },
      key = "<leader>D",
      desc = "searcher: mark the subroot invisible",
      callback = actions.mark_subroot_invisible,
    },
    {
      modes = { "n", "x" },
      key = "<leader>dd",
      desc = "searcher: mark the node invisible",
      callback = actions.mark_node_invisible,
    },
    {
      modes = { "n", "x" },
      key = "[i",
      desc = "searcher: goto the parent line",
      callback = actions.goto_lnum_parent,
    },
    {
      modes = { "n", "x" },
      key = "]i",
      desc = "searcher: goto the lastchild line",
      callback = actions.goto_lnum_lastchild,
    },
    {
      modes = { "n", "x" },
      key = "oA",
      desc = "searcher: add to ai (full subtree)",
      callback = actions.add_subtree_to_ai,
    },
    {
      modes = { "n", "x" },
      key = "oa",
      desc = "searcher: add to ai",
      callback = actions.add_node_to_ai,
    },
    {
      modes = { "n", "x" },
      key = "oc",
      desc = "searcher: copy filepath",
      callback = actions.copy_node_filepath,
    },
    {
      modes = { "n" },
      key = "oi",
      aliases = { "K" },
      desc = "searcher: file info",
      callback = actions.show_node_info,
    },
    {
      modes = { "n" },
      key = "zh",
      desc = "searcher: collapse recursively",
      callback = actions.collapse_node_recursively,
    },
    {
      modes = { "n" },
      key = "zl",
      desc = "searcher: expand recursively",
      callback = actions.expand_node_recursively,
    },
  }

  ---@type stl.t.IKeymap[]
  local preset_keymaps_replacer = {
    {
      modes = { "n", "x" },
      key = "<C-a><cr>",
      aliases = { "<D-cr>", "<M-cr>" },
      desc = "searcher: replace all files",
      callback = actions.replace_all,
    },
    {
      modes = { "n", "x" },
      key = "<leader><cr>",
      desc = "search: replace file",
      callback = actions.replace_in_node,
    },
    {
      modes = { "n", "x" },
      key = ".",
      desc = "searcher: change root",
      callback = actions.attach_node,
    },
    {
      modes = { "n", "x" },
      key = "<Backspace>",
      desc = "searcher: change root to parent",
      callback = actions.attach_parent,
    },
    {
      modes = { "i", "n", "x" },
      key = "<Enter>",
      desc = "searcher: open",
      callback = actions.open_node,
    },
    {
      modes = { "i", "n", "x" },
      key = "<C-h>",
      desc = "searcher: collapse or parent",
      callback = actions.collapse_node,
    },
    {
      modes = { "i", "n", "x" },
      key = "<C-l>",
      desc = "searcher: expand or open",
      callback = actions.advance_node,
    },
    {
      modes = { "n", "x" },
      key = "<Tab>",
      desc = "searcher: toggle selection",
      callback = actions.toggle_selection,
    },
    {
      modes = { "n", "x" },
      key = "<leader>D",
      desc = "searcher: mark the subroot invisible",
      callback = actions.mark_subroot_invisible,
    },
    {
      modes = { "n", "x" },
      key = "<leader>dd",
      desc = "searcher: mark the node invisible",
      callback = actions.mark_node_invisible,
    },
    {
      modes = { "n", "x" },
      key = "[i",
      desc = "searcher: goto the parent line",
      callback = actions.goto_lnum_parent,
    },
    {
      modes = { "n", "x" },
      key = "]i",
      desc = "searcher: goto the lastchild line",
      callback = actions.goto_lnum_lastchild,
    },
    {
      modes = { "n", "x" },
      key = "oA",
      desc = "searcher: add to ai (full subtree)",
      callback = actions.add_subtree_to_ai,
    },
    {
      modes = { "n", "x" },
      key = "oa",
      desc = "searcher: add to ai",
      callback = actions.add_node_to_ai,
    },
    {
      modes = { "n", "x" },
      key = "oc",
      desc = "searcher: copy filepath",
      callback = actions.copy_node_filepath,
    },
    {
      modes = { "n" },
      key = "oi",
      aliases = { "K" },
      desc = "searcher: file info",
      callback = actions.show_node_info,
    },
    {
      modes = { "n" },
      key = "zh",
      desc = "searcher: collapse recursively",
      callback = actions.collapse_node_recursively,
    },
    {
      modes = { "n" },
      key = "zl",
      desc = "searcher: expand recursively",
      callback = actions.expand_node_recursively,
    },
  }

  ---@type stl.t.IKeymap[]
  local preset_keymaps_result = {
    {
      modes = { "n", "x" },
      key = "<C-a><cr>",
      aliases = { "<D-cr>", "<M-cr>" },
      desc = "searcher: replace all files",
      callback = actions.replace_all,
    },
    {
      modes = { "n", "x" },
      key = "<leader><cr>",
      desc = "search: replace file",
      callback = actions.replace_in_node,
    },
    {
      modes = { "n", "x" },
      key = ".",
      desc = "searcher: change root",
      callback = actions.attach_node,
    },
    {
      modes = { "n", "x" },
      key = "<Backspace>",
      desc = "searcher: change root to parent",
      callback = actions.attach_parent,
    },
    {
      modes = { "n", "x" },
      key = "<Enter>",
      aliases = { "w" },
      desc = "searcher: open",
      callback = actions.open_node,
    },
    {
      modes = { "n", "x" },
      key = "<Right>",
      aliases = { "<C-l>" },
      desc = "searcher: expand or open",
      callback = actions.advance_node,
    },
    {
      modes = { "n", "x" },
      key = "<Left>",
      aliases = { "<C-h>" },
      desc = "searcher: collapse or parent",
      callback = actions.collapse_node,
    },
    {
      modes = { "n" },
      key = "l",
      desc = "searcher: expand or open",
      callback = actions.advance_node,
    },
    {
      modes = { "n" },
      key = "h",
      desc = "searcher: collapse or parent",
      callback = actions.collapse_node,
    },
    {
      modes = { "n", "x" },
      key = "<2-LeftMouse>",
      desc = "searcher: toggle",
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
      desc = "searcher: toggle selection",
      callback = actions.toggle_selection,
    },
    {
      modes = { "n", "x" },
      key = "<leader>D",
      aliases = { "D" },
      desc = "searcher: mark the subroot invisible",
      callback = actions.mark_subroot_invisible,
    },
    {
      modes = { "n", "x" },
      key = "<leader>dd",
      aliases = { "dd" },
      desc = "searcher: mark the node invisible",
      callback = actions.mark_node_invisible,
    },
    {
      modes = { "n", "x" },
      key = "[i",
      desc = "searcher: goto the parent line",
      callback = actions.goto_lnum_parent,
    },
    {
      modes = { "n", "x" },
      key = "]i",
      desc = "searcher: goto the lastchild line",
      callback = actions.goto_lnum_lastchild,
    },
    {
      modes = { "n", "x" },
      key = "oA",
      desc = "searcher: add to ai (full subtree)",
      callback = actions.add_subtree_to_ai,
    },
    {
      modes = { "n", "x" },
      key = "oa",
      desc = "searcher: add to ai",
      callback = actions.add_node_to_ai,
    },
    {
      modes = { "n", "x" },
      key = "oc",
      desc = "searcher: copy filepath",
      callback = actions.copy_node_filepath,
    },
    {
      modes = { "n" },
      key = "oi",
      aliases = { "K" },
      desc = "searcher: file info",
      callback = actions.show_node_info,
    },
    {
      modes = { "n" },
      key = "zh",
      desc = "searcher: collapse recursively",
      callback = actions.collapse_node_recursively,
    },
    {
      modes = { "n" },
      key = "zl",
      desc = "searcher: expand recursively",
      callback = actions.expand_node_recursively,
    },
  }

  local composer = era.m.searcher.BasicComposer.new({
    uuid = searcher_uuid,
    name = fullname,
    permanent = permanent,

    flags = flags,
    height = height,
    width = width,

    keymaps_common = keymaps_common and vim.list_extend(preset_keymaps_common, keymaps_common) or preset_keymaps_common,
    keymaps_finder = keymaps_finder and vim.list_extend(preset_keymaps_finder, keymaps_finder) or preset_keymaps_finder,
    keymaps_replacer = keymaps_replacer and vim.list_extend(preset_keymaps_replacer, keymaps_replacer)
      or preset_keymaps_replacer,
    keymaps_result = keymaps_result and vim.list_extend(preset_keymaps_result, keymaps_result) or preset_keymaps_result,
    keymaps_preview = keymaps_preview,

    search_pattern = o_search_pattern,
    search_pattern_history = search_pattern_history,
    finder_title = title,

    replace_pattern = o_replace_pattern,
    replace_pattern_history = replace_pattern_history,
    replacer_title = "Replace",
    flag_replace = o_flag_replace,

    result_number = true,

    result_status = function()
      local inputs = self._published_search_inputs ---@type era.m.searcher.composer.filetree.ISearchInputs|nil
      if not self._published_search_limit_reached or inputs == nil then
        return nil, nil
      end
      return string.format("LIMIT %d", inputs.max_matches), "picker_result_limit"
    end,

    result_tree = treeview,
    ---@type era.m.searcher.result.IDraw
    render_result = function()
      return treeview:publish({
        mode = o_flag_viewtype:snapshot(),
        rootuuid = self._uuid_root,
        orders = self._uuids_order,
        foldempty = o_flag_foldempty:snapshot(),
        only_matched = self._published_search_inputs ~= nil and self._published_search_inputs.search_pattern ~= "",
        only_selected = o_flag_selected:snapshot(),
        list_text = "ancestry",
      })
    end,

    preview_tree = function()
      local key = self:__retrieve_nodeuuid__()
      local entry = key and treeview:retrieve(key)
      if entry and entry.nodetype == "container" then
        local data = treeview:data(key)
        if data then
          return { owner = treeview, key = key, foldempty = o_flag_foldempty:snapshot(), title = data.filepath }
        end
      end
    end,
    ---@type era.m.searcher.preview.IDraw|nil
    render_preview = preview and function(bufnr)
      local frame = treeview:frame()
      local nodeuuid, lnum = self:__retrieve_nodeuuid__(frame) ---@type string|nil, integer
      if nodeuuid == nil then
        self._last_preview_filepath = nil
        if lnum == 0 then
          -- An empty result set has no current row; keep the preview empty instead of presenting it as an invariant failure.
          vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, {})
          return {
            cursorline = false,
            number = false,
            title = "",
            wrap = false,
            whitespaces = false,
          }
        end

        local lines = { string.format("Error: cannot retrieve node by the given lnum: %d", lnum) } ---@type string[]
        vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)

        ---@type era.m.searcher.preview.IDrawResult
        local result = {
          cursorline = true,
          number = true,
          title = string.format("Unknown lnum(%d)", lnum),
          wrap = true,
          whitespaces = nil,
          lnum = 1,
        }
        return result
      end

      local _, data, nodestate = self:__retrieve__(nodeuuid, frame)
      local force = data.filepath ~= self._last_preview_filepath ---@type boolean
      self._last_preview_filepath = data.filepath ---@type string|nil

      local rootdata = treeview:data(treeview:root_key(frame), frame) ---@type era.view.result_paths.IFile|nil
      local filepath = data.filepath ---@type string
      local relative_filepath = rootdata ~= nil and yoz.canonical_path.relative(rootdata.filepath, filepath, false)
        or filepath

      if nodestate.nodetype == "container" then
        ---@cast nodestate          era.m.searcher.view.filetree.IEntry
        ---@type era.m.searcher.preview.IDrawResult
        local result = {
          cursorline = true,
          number = true,
          title = relative_filepath,
          whitespaces = false,
          wrap = false,
          lnum = 1,
        }
        return result
      end

      if nodestate.nodetype == "leaf" then
        ---@cast nodestate          era.m.searcher.view.filetree.IEntry
        if nodestate.locations ~= nil and #nodestate.locations > 0 then
          ---@diagnostic disable-next-line: cast-local-type
          nodestate = nodestate.locations[1]
        end
      end
      ---@cast nodestate            era.m.searcher.view.filetree.IEntry

      local leafnode = nodestate.nodetype == "location" and treeview:retrieve(nodestate.leafuuid) or nodestate
      ---@cast leafnode             era.m.searcher.view.filetree.IEntry

      local locations = leafnode and leafnode.locations or nil ---@type era.m.searcher.view.filetree.ILocationEntry[]|nil
      local match_offsets = {} ---@type integer[]

      if locations ~= nil then
        local L = #locations ---@type integer
        for i = 1, L, 1 do
          local location = locations[i] ---@type era.m.searcher.view.filetree.ILocationEntry
          if treeview:isvisible(location.locationuuid) then
            match_offsets[#match_offsets + 1] = location.match.preview.offset
          end
        end
      end

      local location_current ---@type era.m.searcher.view.filetree.ILocationEntry|nil
      if nodestate.nodetype == "location" then
        ---@cast nodestate          era.m.searcher.view.filetree.ILocationEntry
        location_current = nodestate
      else
        if locations ~= nil and #locations > 0 then
          location_current = locations[1] ---@type era.m.searcher.view.filetree.ILocationEntry
        end
      end

      ---@type era.m.searcher.IPlainfileViewContext
      local plainfile_context = {
        flag_case_sensitive = o_flag_case_sensitive,
        flag_regex = o_flag_regex,
        flag_replace = o_flag_replace,
        search_pattern = o_search_pattern,
        replace_pattern = o_replace_pattern,

        filepath = filepath,
        filematch = leafnode.filematch,
        match_offsets = match_offsets,
        offset_current = location_current ~= nil and location_current.match.preview.offset or -1,
      }
      plainfile:render(plainfile_context, bufnr, filepath, force)

      ---@type era.m.searcher.preview.IDrawResult
      local result = {
        cursorline = true,
        number = true,
        title = relative_filepath,
        whitespaces = true,
        wrap = false,
        lnum = nodestate.lnum,
        col = nodestate.col,
      }
      return result
    end or nil,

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
    on_refresh = function(searcher, force)
      on_refresh(self, force)

      searcher:mark_preview_dirty()
      searcher:mark_result_flags_dirty()
      searcher:mark_result_dirty()
    end,
  })

  self.uuid = searcher_uuid
  self.fullname = fullname

  self.finder = composer.finder
  self.result = composer.result
  self.preview = composer.preview

  self.excludes = o_excludes
  self.flag_exclude = o_flag_exclude
  self.flag_foldempty = o_flag_foldempty
  self.flag_gitignore = o_flag_gitignore
  self.flag_limit_matches = o_flag_limit_matches
  self.flag_regex = o_flag_regex
  self.flag_replace = o_flag_replace
  self.flag_case_sensitive = o_flag_case_sensitive
  self.flag_selected = o_flag_selected
  self.includes = o_includes
  self.max_filesize = o_max_filesize
  self.max_matches = o_max_matches
  self.search_pattern = o_search_pattern
  self.rootpath = o_rootpath
  self.replace_pattern = o_replace_pattern

  self._disposed = false
  self._filetree = filetree
  self._frecency = frecency
  self._composer = composer
  self._plainfile = plainfile
  self._file_search = file_search
  self._published_search_inputs = nil
  self._published_search_limit_reached = false
  self._published_replace_error = nil
  self._unhide_on_publish = false
  self._search_indicator_hl_index = nil
  self._search_indicator_started_at = nil
  self._search_indicator_frame = nil
  self._search_indicator_title = nil
  self._search_schedule_pending = false
  self._scheduler_search = scheduler_search
  self._treeview = treeview

  self._last_preview_filepath = nil
  self._uuid_root = nil
  self._uuids_file = {}
  self._uuids_order = {}

  self._on_attached = on_attached
  self._on_confirm = on_confirm
  self._on_disposed = on_disposed
  self._observer_unsubs = nil

  local observer_unsubs = {} ---@type stl.c.IUnsubscribable[]

  observer_unsubs[#observer_unsubs + 1] = stl.fn.observe({
    o_search_pattern,
    o_flag_foldempty,
    o_flag_limit_matches,
    o_flag_regex,
    o_flag_replace,
    o_flag_case_sensitive,
    o_flag_selected,
    o_flag_viewtype,
  }, function()
    composer:mark_result_flags_dirty()
  end, true)
  observer_unsubs[#observer_unsubs + 1] = stl.fn.observe({ o_flag_selected, o_flag_viewtype }, function()
    composer:mark_result_dirty()
  end, true)
  ---@type stl.c.Observable[]
  local search_observables = {
    o_excludes,
    o_flag_exclude,
    o_flag_gitignore,
    o_flag_limit_matches,
    o_flag_regex,
    o_flag_case_sensitive,
    o_includes,
    o_max_filesize,
    o_max_matches,
    o_rootpath,
    o_search_pattern,
  }
  for _, observable in ipairs(search_observables) do
    observer_unsubs[#observer_unsubs + 1] = observable:subscribe(
      stl.c.Subscriber.new({
        on_next = function()
          self:schedule_search()
        end,
      }),
      true
    )
  end
  -- Replacement inputs only change previews, and an edit of them waited mostly on the debounce.
  for _, observable in ipairs({ o_flag_replace, o_replace_pattern }) do
    observer_unsubs[#observer_unsubs + 1] = observable:subscribe(
      stl.c.Subscriber.new({
        on_next = function()
          self:schedule_search(true)
        end,
      }),
      true
    )
  end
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
  self:__stop_search_indicator__(false)

  local fullname = self.fullname
  local on_dispose = self._on_disposed ---@type era.m.searcher.composer.filetree.IOnDisposed
  local composer = self._composer ---@type era.m.searcher.BasicComposer
  local plainfile = self._plainfile ---@type era.m.searcher.PlainfileView
  local file_search = self._file_search ---@type era.m.searcher.FileSearch
  local scheduler_search = self._scheduler_search ---@type stl.c.Scheduler
  local treeview = self._treeview ---@type era.m.searcher.FiletreeView
  local observer_unsubs = self._observer_unsubs ---@type stl.c.IUnsubscribable[]|nil
  self._observer_unsubs = nil

  local ok_file_search, error_file_search = pcall(file_search.dispose, file_search)
  local ok_scheduler_cancel, error_scheduler_cancel = pcall(scheduler_search.cancel, scheduler_search)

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
    local ok1, error1 = pcall(scheduler_search.dispose, scheduler_search)
    local ok2, error2 = pcall(treeview.dispose, treeview)
    local ok3, error3 = pcall(composer.dispose, composer)
    local ok4, error4 = pcall(plainfile.dispose, plainfile)
    local ok6, error6 = pcall(on_dispose)

    if not (ok1 and ok2 and ok3 and ok4 and ok6 and ok_file_search and ok_scheduler_cancel) then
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
          error_file_search = not ok_file_search and error_file_search or nil,
          error_scheduler_cancel = not ok_scheduler_cancel and error_scheduler_cancel or nil,
          error_observers = not ok_unsubs and error_unsubs or nil,
        },
      })
    end
  end)

  self.finder = nil
  self.result = nil
  self.preview = nil

  self.excludes = nil
  self.flag_exclude = nil
  self.flag_foldempty = nil
  self.flag_gitignore = nil
  self.flag_limit_matches = nil
  self.flag_regex = nil
  self.flag_replace = nil
  self.flag_case_sensitive = nil
  self.flag_selected = nil
  self.includes = nil
  self.max_filesize = nil
  self.max_matches = nil
  self.search_pattern = nil
  self.rootpath = nil
  self.replace_pattern = nil

  self._frecency = nil
  self._composer = nil
  self._plainfile = nil
  self._file_search = nil
  self._published_search_inputs = nil
  self._published_search_limit_reached = nil
  self._published_replace_error = nil
  self._unhide_on_publish = false
  self._search_indicator_hl_index = nil
  self._search_indicator_started_at = nil
  self._search_indicator_frame = nil
  self._search_indicator_title = nil
  self._search_schedule_pending = nil
  self._scheduler_search = nil
  self._treeview = nil

  self._last_preview_filepath = nil
  self._uuid_root = nil
  self._uuids_file = nil
  self._uuids_order = nil

  self._on_attached = nil
  self._on_confirm = nil
  self._on_disposed = nil
end

---@return boolean
function M:isdisposed()
  return self._disposed
end

---@param uuid                          string
---@return boolean
function M:isexistent(uuid)
  return self._filetree:contains(uuid)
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
---@return era.m.searcher.FiletreeComposer
function M:attach(rootuuid)
  self:__health__()
  if self._uuid_root == rootuuid then
    return self
  end

  local filetree = self._filetree ---@type era.view.ResultPaths
  local data = filetree:get(rootuuid) ---@type era.view.result_paths.IFile|nil
  if data == nil then
    stl.reporter.error({
      from = __module_name__,
      subject = "attach",
      message = string.format("Cannot find node by the given uuid: %s", rootuuid),
    })
    return self
  end

  local treeview = self._treeview ---@type era.m.searcher.FiletreeView

  self._uuid_root = rootuuid
  self:schedule_search()

  self._on_attached(self, data.filepath)
  return self
end

---@return era.m.searcher.FiletreeComposer
function M:mark_result_dirty()
  self:__health__()
  self._composer:mark_result_dirty()
  return self
end

---@return era.m.searcher.FiletreeComposer
function M:mark_result_flags_dirty()
  self:__health__()
  self._composer:mark_result_flags_dirty()
  return self
end

---@param rootpath                      string Canonical rootpath or OS rootpath at ingress.
---@param cwd                           string Canonical cwd or OS cwd at ingress.
---@param filepaths                     string[]
---@return era.m.searcher.FiletreeComposer
function M:reset_filepaths(rootpath, cwd, filepaths)
  self:__health__()

  self._published_search_inputs = nil
  self._published_search_limit_reached = false
  self._published_replace_error = nil
  self:mark_result_flags_dirty()

  local frecency = self._frecency ---@type stl.c.Frecency|nil
  local treeview = self._treeview ---@type era.m.searcher.FiletreeView

  rootpath = yoz.canonical_path.from_os_path(rootpath, false) ---@type string
  cwd = yoz.canonical_path.from_os_path(cwd, false) ---@type string
  treeview:reset_filepaths(cwd, filepaths)

  local uuid_root = require("era.view.result_paths").key(rootpath) ---@type string
  local uuid_cwd = require("era.view.result_paths").key(cwd) ---@type string
  local uuids_file = self._treeview:collect_file_uuids(uuid_cwd) ---@type string[]
  local uuids_order = vim.list_slice(uuids_file) ---@type string[]

  if frecency ~= nil then
    local scores = frecency_scores(frecency, uuids_order) ---@type table<string, number>
    table.sort(uuids_order, function(a, b)
      return scores[a] > scores[b]
    end)
  end

  self._last_preview_filepath = nil
  self._uuid_root = uuid_root
  self._uuids_file = uuids_file
  self._uuids_order = uuids_order
  self._on_attached(self, rootpath)
  return self
end

---@param immediate                     ?boolean Search on the next tick instead of after the debounce.
---@return nil
function M:schedule_search(immediate)
  self:__health__()
  if self._search_schedule_pending then
    return
  end

  self._search_schedule_pending = true
  vim.schedule(function()
    if not self._disposed then
      self._search_schedule_pending = false
    end
  end)

  local generation = self._file_search:invalidate() ---@type integer

  local search_pattern = self.search_pattern:snapshot() ---@type string
  if #search_pattern < 1 then
    self._scheduler_search:cancel()
    self:__stop_search_indicator__()
    self:__clear_search_projection__()
    return
  end
  self:__start_search_indicator__()
  self._scheduler_search:schedule({ context = generation, immediate = immediate })
end

---@protected
---@return nil
function M:__start_search_indicator__()
  if self._search_indicator_started_at ~= nil then
    return
  end
  self._search_indicator_started_at = vim.uv.hrtime()
end

---@protected
---@return nil
function M:__pulse_search_indicator__()
  local started_at = self._search_indicator_started_at ---@type integer|nil
  if started_at == nil or vim.uv.hrtime() - started_at < SEARCH_INDICATOR_DELAY_NS then
    return
  end

  local previous_frame = self._search_indicator_frame ---@type string|nil
  local title = self._search_indicator_title ---@type string|nil
  local current_title = vim.trim(self.finder.title) ---@type string
  local rendered_title = previous_frame ~= nil and title ~= nil and string.format("%s %s", previous_frame, title) or nil ---@type string|nil
  if title == nil or current_title ~= rendered_title then
    title = current_title
    self._search_indicator_title = title
  end

  local frame = stl.anim.spinner() ---@type string
  if frame == previous_frame and current_title == rendered_title then
    return
  end

  local hl_index = self._search_indicator_hl_index or 0 ---@type integer
  if frame ~= previous_frame then
    hl_index = hl_index % #SEARCH_INDICATOR_HIGHLIGHTS + 1
    self._search_indicator_hl_index = hl_index
  end

  self._search_indicator_frame = frame
  self.finder:set_title(title, {
    text = frame,
    hl = SEARCH_INDICATOR_HIGHLIGHTS[hl_index],
  })
end

---@protected
---@param restore_title                 ?boolean
---@return nil
function M:__stop_search_indicator__(restore_title)
  local frame = self._search_indicator_frame ---@type string|nil
  local title = self._search_indicator_title ---@type string|nil
  if frame ~= nil and title ~= nil then
    local current_title = vim.trim(self.finder.title) ---@type string
    if current_title ~= string.format("%s %s", frame, title) then
      title = current_title
    end
  end

  self._search_indicator_started_at = nil
  self._search_indicator_frame = nil
  self._search_indicator_title = nil
  self._search_indicator_hl_index = nil
  if frame ~= nil and title ~= nil and restore_title ~= false then
    pcall(self.finder.set_title, self.finder, title)
  end
end

----------------------------------------------------------------------------------------------------

---@protected
---@return integer[]
function M:__collect_selected_lnums__()
  self:__health__()
  return self._treeview:collect_selected_rows()
end

---@param offset_current                integer
---@param leafnodestate                 era.m.searcher.view.filetree.IEntry
---@return integer[]
function M:__collect_remain_offsets__(offset_current, leafnodestate)
  local treeview = self._treeview ---@type era.m.searcher.FiletreeView
  local offsets_remain = {} ---@type integer[]
  if leafnodestate.locations ~= nil then
    for _, location in ipairs(leafnodestate.locations) do
      local offset = location.match.preview.offset ---@type integer
      if offset ~= offset_current and treeview:isvisible(location.locationuuid) then
        offsets_remain[#offsets_remain + 1] = offset
      end
    end
  end
  return offsets_remain
end

---@return integer|nil
function M:__focus_source_win__()
  local tabnr = vim.api.nvim_get_current_tabpage() ---@type integer
  local winnr_sourcefile = dot.tab.retrieve_winnr_sourcefile(tabnr) ---@type integer|nil
  if winnr_sourcefile ~= nil and vim.api.nvim_win_is_valid(winnr_sourcefile) then
    vim.api.nvim_tabpage_set_win(tabnr, winnr_sourcefile)
  else
    winnr_sourcefile = nil
  end
  return winnr_sourcefile
end

---@protected
---@return boolean
function M:__has_selected_node__()
  self:__health__()
  return self._treeview:has_selected()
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
---@return era.m.searcher.composer.filetree.ISearchInputs
function M:__snapshot_search_inputs__()
  local rootpath = self.rootpath:snapshot() ---@type string
  if rootpath ~= "" then
    rootpath = yoz.canonical_path.from_os_path(rootpath, false)
  end
  return {
    excludes = vim.list_slice(self.excludes:snapshot()),
    flag_case_sensitive = self.flag_case_sensitive:snapshot(),
    flag_exclude = self.flag_exclude:snapshot(),
    flag_gitignore = self.flag_gitignore:snapshot(),
    flag_limit_matches = self.flag_limit_matches:snapshot(),
    flag_regex = self.flag_regex:snapshot(),
    flag_replace = self.flag_replace:snapshot(),
    includes = vim.list_slice(self.includes:snapshot()),
    max_filesize = self.max_filesize:snapshot(),
    max_matches = self.max_matches:snapshot(),
    replace_pattern = self.replace_pattern:snapshot(),
    rootpath = rootpath,
    search_pattern = self.search_pattern:snapshot(),
  }
end

---@protected
---@param request                       era.m.searcher.file_search.IRequest
---@return boolean
function M:__is_search_request_current__(request)
  ---@type era.m.searcher.composer.filetree.ISearchRequestContext
  local context = request.context
  return stl.fn.equals_deep(context.inputs, self:__snapshot_search_inputs__())
end

---@protected
---@return boolean
function M:__is_search_projection_current__()
  local inputs = self._published_search_inputs ---@type era.m.searcher.composer.filetree.ISearchInputs|nil
  return inputs ~= nil and self._treeview:is_current() and stl.fn.equals_deep(inputs, self:__snapshot_search_inputs__())
end

---@protected
---@param subject                       string
---@return boolean
function M:__require_current_search_projection__(subject)
  if self:__is_search_projection_current__() then
    return true
  end

  stl.reporter.warn({
    from = self.fullname,
    subject = subject,
    message = "Search results are stale; wait for the current search before replacing files.",
  })
  return false
end

---@protected
---@param subject                       string
---@return boolean
function M:__require_exhaustive_search_projection__(subject)
  if not self:__require_current_search_projection__(subject) then
    return false
  end
  if not self._published_search_limit_reached then
    return true
  end

  stl.reporter.warn({
    from = self.fullname,
    subject = subject,
    message = "Search results reached the match limit; disable the limit and wait for a complete search before replacing all files.",
  })
  return false
end

---@protected
---@param subject                       string
---@return boolean
function M:__require_replaceable_pattern__(subject)
  local replace_error = self._published_replace_error ---@type string|nil
  if replace_error == nil then
    return true
  end

  stl.reporter.warn({
    from = self.fullname,
    subject = subject,
    message = "Replacing cannot use this pattern:\n" .. replace_error,
  })
  return false
end

---@protected
---@return era.m.searcher.file_search.IRequest|nil
---@return string|nil
function M:__snapshot_search_request__()
  local inputs = self:__snapshot_search_inputs__()
  local rootpath = inputs.rootpath ---@type string
  local os_rootpath = yoz.canonical_path.to_os_path(rootpath) ---@type string
  if not yoz.path.is_exist(os_rootpath) then
    return nil, string.format("Root path does not exist: %s", rootpath)
  end

  local cwd = rootpath ---@type string
  local specified_filepath = nil ---@type string|nil

  if not yoz.path.is_exist_directory(os_rootpath) then
    cwd = yoz.canonical_path.dirname(rootpath, false) ---@type string
    specified_filepath = rootpath ---@type string
  end

  local _, replace_error = yoz.replace.check_pattern({
    search_pattern = inputs.search_pattern,
    flag_regex = inputs.flag_regex,
    flag_case_sensitive = inputs.flag_case_sensitive,
  })

  ---@type era.m.searcher.view.filetree.ISearchParams
  local params = {
    cwd = cwd,
    specified_filepath = specified_filepath,
    excludes = inputs.excludes,
    includes = inputs.includes,

    flag_case_sensitive = inputs.flag_case_sensitive,
    flag_exclude = inputs.flag_exclude,
    flag_gitignore = inputs.flag_gitignore,
    flag_regex = inputs.flag_regex,
    flag_replace = inputs.flag_replace,
    max_filesize = inputs.max_filesize,
    max_matches = inputs.flag_limit_matches and inputs.max_matches or nil,

    search_pattern = inputs.search_pattern,
    replace_pattern = inputs.replace_pattern,
    replace_error = replace_error,
  }

  ---@type era.m.searcher.composer.filetree.ISearchRequestContext
  local context = {
    inputs = inputs,
    rootpath = rootpath,
    params = params,
  }

  local treeview = self._treeview ---@type era.m.searcher.FiletreeView
  return {
    options = treeview:build_search_options(params),
    context = context,
  }, nil
end

---@protected
---@return nil
function M:__submit_search__()
  local request, err = self:__snapshot_search_request__()
  if request == nil then
    self._file_search:fail_current("snapshot", err, nil)
    return
  end

  ---@type era.m.searcher.composer.filetree.ISearchRequestContext
  local context = request.context
  if #context.params.search_pattern < 1 then
    self:__clear_search_projection__()
    return
  end
  self._file_search:submit(request)
end

---@protected
---@return nil
function M:__clear_search_projection__()
  local rootpath = yoz.canonical_path.from_os_path(self.rootpath:snapshot(), false) ---@type string
  local treeview = self._treeview ---@type era.m.searcher.FiletreeView
  self._published_search_inputs = nil
  self._published_search_limit_reached = false
  self._published_replace_error = nil
  treeview:reset_filepaths(rootpath, {})

  self._last_preview_filepath = nil
  self._uuid_root = yoz.canonical_path.is_absolute(rootpath) and require("era.view.result_paths").key(rootpath) or nil
  self._uuids_file = {}
  self._uuids_order = {}
  self:mark_result_flags_dirty()
  self:mark_result_dirty()
end

---@protected
---@param request                       era.m.searcher.file_search.IRequest
---@param raw_result                    yoz.search.ISearchFileResult
---@return nil
function M:__publish_search__(request, raw_result)
  ---@type era.m.searcher.composer.filetree.ISearchRequestContext
  local context = request.context
  local treeview = self._treeview ---@type era.m.searcher.FiletreeView
  local result = treeview:normalize_search_result(context.params, raw_result) ---@type era.m.searcher.view.filetree.ISearchResult
  self:__apply_search_result__(context, result)
end

---@protected
---@param context                       era.m.searcher.composer.filetree.ISearchRequestContext
---@param result                        era.m.searcher.view.filetree.ISearchResult
---@return nil
function M:__apply_search_result__(context, result)
  local rootpath = context.rootpath ---@type string
  local params = context.params ---@type era.m.searcher.view.filetree.ISearchParams
  local cwd = params.cwd ---@type string

  local frecency = self._frecency ---@type stl.c.Frecency|nil
  local treeview = self._treeview ---@type era.m.searcher.FiletreeView

  local items = result.items ---@type era.m.searcher.view.filetree.ISearchedItem[]

  local filepaths = {} ---@type string[]
  local uuids = {} ---@type string[]
  do
    local N, i, j, k = #items, 1, 0, 0 ---@type integer, integer, integer
    while i <= N do
      local item = items[i] ---@type era.m.searcher.view.filetree.ISearchedItem
      local nodeuuid = item.uuid ---@type string

      j = i + 1 ---@type integer
      while j <= N and items[j].uuid == nodeuuid do
        j = j + 1
      end

      k = k + 1
      filepaths[k] = item.filepath ---@type string
      uuids[k] = item.uuid ---@type string

      i = j
    end
  end

  -- Replace mode tells why a pattern has no replacements once, not again for each edit of the replacement.
  local published = self._published_search_inputs ---@type era.m.searcher.composer.filetree.ISearchInputs|nil
  local told = published ~= nil and published.flag_replace and self._published_replace_error ~= nil ---@type boolean

  self:reset_filepaths(rootpath, cwd, filepaths)
  if self._unhide_on_publish then
    self._unhide_on_publish = false
    treeview:reset_hidden()
  end
  treeview:publish_search_result(result, uuids)

  if frecency ~= nil then
    local scores = frecency_scores(frecency, uuids) ---@type table<string, number>
    stl.table.stable_sort(uuids, function(a, b)
      return scores[b] - scores[a]
    end)
  end

  self._published_search_inputs = context.inputs
  self._published_search_limit_reached = result.limit_reached
  self._published_replace_error = params.replace_error
  self._uuids_order = uuids
  self:mark_result_flags_dirty()
  self:mark_result_dirty()

  if params.flag_replace and params.replace_error ~= nil and not told then
    stl.reporter.warn({
      from = self.fullname,
      subject = "replace",
      message = "Replacing cannot use this pattern, so the results show no replacements:\n" .. params.replace_error,
    })
  end
end

---Moves one step forward from `nodeuuid` alone: a collapsed directory or file expands, an expanded directory stays
---put, and a file or location opens. List rows ignore expansion and only open.
---@param nodeuuid                      string
---@return nil
function M:__advance_node__(nodeuuid)
  local treeuuid, _, nodestate = self:__retrieve__(nodeuuid)
  local expandable = nodestate.nodetype == "container" or nodestate.locations ~= nil and #nodestate.locations > 0
  if expandable and nodestate.collapsed and not self._treeview:is_list() then
    self._treeview:collapse(treeuuid, "expand", false)
    self._composer:mark_result_dirty()
  elseif nodestate.nodetype ~= "container" then
    if self._on_confirm == nil then
      self:__open_node__(nodeuuid, false)
    else
      self:__resolve_confirmation__(nodeuuid, false)
    end
  end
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
---@param selected                      boolean Open the selected files in place of the node while some are selected.
---@return nil
function M:__open_node__(nodeuuid, selected)
  local treeuuid, data, nodestate = self:__retrieve__(nodeuuid)

  local composer = self._composer ---@type era.m.searcher.BasicComposer
  local treeview = self._treeview ---@type era.m.searcher.FiletreeView

  if selected and self:__has_selected_node__() then
    local last_nodestate = nodestate
    local filepaths = {} ---@type string[]
    local seen = {} ---@type table<string, true>
    for _, uuid in ipairs(treeview:selected_keys(true)) do
      local selected_data = treeview:data(uuid)
      treeview:set_selected(uuid, false)
      if selected_data and selected_data.filetype == "file" and not seen[selected_data.filepath] then
        seen[selected_data.filepath] = true
        filepaths[#filepaths + 1] = selected_data.filepath
      end
    end

    if #filepaths > 0 then
      ---@cast last_nodestate             era.m.searcher.view.filetree.IEntry
      local locations = last_nodestate.locations
      local first_location = locations ~= nil and locations[1] or nil ---@type era.m.searcher.view.filetree.ILocationEntry|nil
      local lnum = first_location and first_location.lnum or nil ---@type integer|nil
      local col = first_location and first_location.col or nil ---@type integer|nil

      local winnr_sourcefile = self:__focus_source_win__() ---@type integer|nil
      if winnr_sourcefile ~= nil and vim.api.nvim_win_is_valid(winnr_sourcefile) then
        vim.api.nvim_set_current_win(winnr_sourcefile)
      end

      composer:close()
      composer:mark_result_dirty()
      dot.win.open_filepaths(winnr_sourcefile, filepaths, lnum, col)
      return
    end
  end

  if nodestate.nodetype == "container" then
    self._treeview:collapse(treeuuid, "toggle", false)
    composer:mark_result_dirty()
    return
  end

  if nodestate.nodetype == "leaf" and nodestate.collapsed and not treeview:is_list() then
    self._treeview:collapse(treeuuid, "expand", false)
    composer:mark_result_dirty()
    return
  end

  local lnum ---@type integer|nil
  local col ---@type integer|nil
  if nodestate.nodetype == "location" then
    lnum = nodestate.lnum ---@type integer|nil
    col = nodestate.col ---@type integer|nil
  else
    if nodestate.locations ~= nil and #nodestate.locations > 0 then
      local first_location = nodestate.locations[1] ---@type era.m.searcher.view.filetree.ILocationEntry
      lnum = first_location.lnum ---@type integer|nil
      col = first_location.col ---@type integer|nil
    end
  end

  local winnr_sourcefile = self:__focus_source_win__() ---@type integer|nil
  if winnr_sourcefile ~= nil and vim.api.nvim_win_is_valid(winnr_sourcefile) then
    vim.api.nvim_set_current_win(winnr_sourcefile)
  end

  composer:close()
  dot.win.open_filepath(winnr_sourcefile, data.filepath, lnum, col)
end

---@param data                          era.view.result_paths.IFile
---@param nodestate                     era.m.searcher.view.filetree.IEntry
---@return boolean
function M:__replace_file__(data, nodestate)
  local locations = nodestate.locations ---@type era.m.searcher.view.filetree.ILocationEntry[]|nil
  if locations == nil then
    return false
  end

  -- Only the listed matches: the file may hold others, past a match limit or brought in by a single replacement.
  local treeview = self._treeview ---@type era.m.searcher.FiletreeView
  local visible = {} ---@type era.m.searcher.view.filetree.ILocationEntry[]
  local match_offsets = {} ---@type integer[]
  for i = 1, #locations, 1 do
    local location = locations[i] ---@type era.m.searcher.view.filetree.ILocationEntry
    if treeview:isvisible(location.locationuuid) then
      visible[#visible + 1] = location
      match_offsets[#match_offsets + 1] = location.match.preview.offset
    end
  end

  if #match_offsets == 0 then
    return false
  end

  local filepath = yoz.canonical_path.to_os_path(data.filepath) ---@type string
  if not unchanged_since_search(nodestate.filematch, filepath) then
    self:__warn_changed__("replace_file", data.filepath)
    return false
  end

  local bufnr = loaded_bufnr(data.filepath) ---@type integer|nil
  if stl.nvim.buf.has_unsaved_changes(bufnr) then
    ---@cast bufnr                      integer
    return self:__replace_unsaved__(bufnr, data.filepath, nodestate, visible)
  end

  local succeed, replace_error = yoz.replace.replace_file_by_matches({
    filepath = filepath,
    search_pattern = self.search_pattern:snapshot(),
    replace_pattern = self.replace_pattern:snapshot(),
    flag_regex = self.flag_regex:snapshot(),
    flag_case_sensitive = self.flag_case_sensitive:snapshot(),
    match_offsets = match_offsets,
  })

  if succeed == true then
    treeview:remove_visible_locations(nodestate)
    restamp(treeview.entries[nodestate.key].filematch, filepath)
    -- A buffer without changes shows the replaced file at once, not when the file is next checked.
    if bufnr ~= nil then
      vim.cmd.checktime(bufnr)
    end
  elseif replace_error ~= nil then
    stl.reporter.error({
      from = self.fullname,
      subject = "replace_file_by_matches",
      message = replace_error,
      details = { filepath = data.filepath },
    })
  end
  return succeed == true
end

---Tells that a file changed after the search listed its matches, which replacement then leaves alone.
---@protected
---@param subject                       string
---@param filepath                      string
---@return nil
function M:__warn_changed__(subject, filepath)
  stl.reporter.warn({
    from = self.fullname,
    subject = subject,
    message = string.format(
      "%s changed after the search; refresh the search to replace in it",
      yoz.canonical_path.relative(yoz.canonical_path.get_cwd(), filepath, false)
    ),
  })
end

---Replaces listed matches of a file in its buffer with unsaved changes rather than in the file: writing the buffer
---would undo a replacement on disk, and reloading it would drop the changes.
---@protected
---@param bufnr                         integer
---@param filepath                      string
---@param leaf                          era.m.searcher.view.filetree.IEntry
---@param locations                     era.m.searcher.view.filetree.ILocationEntry[]
---@return boolean                      Whether any was replaced
function M:__replace_unsaved__(bufnr, filepath, leaf, locations)
  local match_offsets = {} ---@type integer[]
  for i, location in ipairs(locations) do
    match_offsets[i] = location.match.preview.offset
  end
  local replaced, replace_error = era.m.searcher.Unsaved.replace({
    bufnr = bufnr,
    filepath = yoz.canonical_path.to_os_path(filepath),
    match_offsets = match_offsets,
    search_pattern = self.search_pattern:snapshot(),
    replace_pattern = self.replace_pattern:snapshot(),
    flag_regex = self.flag_regex:snapshot(),
    flag_case_sensitive = self.flag_case_sensitive:snapshot(),
  })
  if replaced == nil then
    stl.reporter.error({
      from = self.fullname,
      subject = "replace_unsaved",
      message = replace_error,
      details = { filepath = filepath },
    })
    return false
  end

  local treeview = self._treeview ---@type era.m.searcher.FiletreeView
  local left = 0 ---@type integer
  for i, location in ipairs(locations) do
    if replaced[i] then
      treeview:remove_location(leaf, location.locationuuid)
    else
      left = left + 1
    end
  end
  if left > 0 then
    stl.reporter.warn({
      from = self.fullname,
      subject = "replace_unsaved",
      message = string.format(
        "Left %d of %d matches in %s: the unsaved changes of its buffer changed or moved them",
        left,
        #locations,
        yoz.canonical_path.relative(yoz.canonical_path.get_cwd(), filepath, false)
      ),
    })
  end
  return left < #locations
end

---@param nodeuuid                      string
---@param selected                      boolean Confirm the selected files in place of the node while some are selected.
---@return nil
function M:__resolve_confirmation__(nodeuuid, selected)
  local composer = self._composer ---@type era.m.searcher.BasicComposer
  local treeview = self._treeview ---@type era.m.searcher.FiletreeView
  local frame = treeview:frame()
  local _, data = self:__retrieve__(nodeuuid, frame)
  local rootdata = treeview:data(treeview:root_key(frame), frame) ---@type era.view.result_paths.IFile|nil

  if selected and treeview:has_selected(frame) then
    local filepaths = {} ---@type string[]
    local seen = {} ---@type table<string, true>
    for _, uuid in ipairs(treeview:selected_keys(true, frame)) do
      local selected_data = treeview:data(uuid, frame)
      treeview:set_selected(uuid, false)
      if selected_data and selected_data.filetype == "file" and not seen[selected_data.filepath] then
        seen[selected_data.filepath] = true
        filepaths[#filepaths + 1] = selected_data.filepath
      end
    end

    if #filepaths > 0 then
      composer:close()
      composer:mark_result_dirty()
      self._on_confirm(self, filepaths)
      return
    end
  end

  local filepath = rootdata ~= nil and yoz.canonical_path.relative(rootdata.filepath, data.filepath, false)
    or data.filepath
  composer:close()
  self._on_confirm(self, { filepath })
end

---@param nodeuuid                      string
---@param frame                         ?yoz.ux.treeview.Frame
---@return string
---@return era.view.result_paths.IFile
---@return era.m.searcher.view.filetree.IEntry
function M:__retrieve__(nodeuuid, frame)
  ---@type era.m.searcher.view.filetree.IEntry|nil
  local nodestate = self._treeview:retrieve(nodeuuid, frame)
  if nodestate == nil then
    error(string.format("Cannot retrieve nodestate by the given uuid(%s)", nodeuuid))
  end

  local treeuuid = nodestate.nodetype == "location" and nodestate.leafuuid or nodeuuid ---@type string
  local data = self._treeview:data(treeuuid, frame) ---@type era.view.result_paths.IFile|nil
  if data == nil then
    error(string.format("Cannot retrieve node by the given uuid(%s), nodetype(%s)", nodeuuid, nodestate.nodetype))
  end

  return treeuuid, data, nodestate
end

---@return era.view.result_paths.IFile|nil
function M:__retrieve_filedata__()
  local lnum = self.result.lnum_current:snapshot() ---@type integer
  if lnum < 1 then
    return
  end

  local nodeuuid = self._treeview:retrieve_uuid(lnum) ---@type string|nil
  if nodeuuid == nil then
    return
  end

  local nodestate = self._treeview:retrieve(nodeuuid) ---@type era.m.searcher.view.filetree.IEntry|nil
  if nodestate == nil then
    return
  end

  local fileuuid = nodestate.nodetype == "location" and nodestate.leafuuid or nodeuuid ---@type string
  return self._treeview:data(fileuuid) ---@type era.view.result_paths.IFile|nil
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
  local frame = self._treeview:frame()
  local treeuuid, data, nodestate = self:__retrieve__(nodeuuid, frame)

  local composer = self._composer ---@type era.m.searcher.BasicComposer
  local treeview = self._treeview ---@type era.m.searcher.FiletreeView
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

  if not open or self._on_confirm ~= nil then
    return
  end

  local lnum ---@type integer|nil
  local col ---@type integer|nil
  if nodestate.nodetype == "location" then
    lnum = nodestate.lnum ---@type integer|nil
    col = nodestate.col ---@type integer|nil
  else
    if nodestate.locations ~= nil and #nodestate.locations > 0 then
      local first_location = nodestate.locations[1] ---@type era.m.searcher.view.filetree.ILocationEntry
      lnum = first_location.lnum ---@type integer|nil
      col = first_location.col ---@type integer|nil
    end
  end

  local winnr_sourcefile = self:__focus_source_win__() ---@type integer|nil
  if winnr_sourcefile ~= nil and vim.api.nvim_win_is_valid(winnr_sourcefile) then
    vim.api.nvim_set_current_win(winnr_sourcefile)
  end

  composer:close()
  dot.win.open_filepath(winnr_sourcefile, data.filepath, lnum, col)
end

return M
