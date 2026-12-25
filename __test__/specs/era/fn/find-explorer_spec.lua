local t = require("__test__.support.harness").new()
local fixture = require("__test__.specs.era.fn._support.find-explorer")
local fs = require("__test__.support.fs")

---@param ui                            __test__.support.UI
---@return nil
local function actions(ui)
  ui:lua([[
    prompts,infos={},{}
    stl.reporter.info=function(value) infos[#infos+1]=value end
    ---@param label                     string
    ---@return nil
    function choose(label)
      local frame=surface:frame()
      local rows=frame:rows(1,frame:header().row_count)
      for row,value in ipairs(rows.labels) do
        if value==label or value==label.."/" then picker.result:set_lnum_current(row); return end
      end
      error("missing row "..label)
    end
    ---@param label                     string
    ---@param key                       string
    ---@param input                     ?string
    ---@param hold                      ?boolean
    ---@return nil
    function action(label,key,input,hold)
      choose(label)
      vim.ui.input=function(options,callback)
        prompts[#prompts+1]=options
        if hold then pending_prompt=callback else callback(input) end
      end
      for _,binding in ipairs(props.keymaps_result) do
        if binding.key==key then binding.callback(); return end
      end
      error("missing action "..key)
    end
    ---@param label                     string
    ---@return boolean
    function present(label)
      local frame=surface:frame()
      local labels=frame:rows(1,frame:header().row_count).labels
      return vim.list_contains(labels,label) or vim.list_contains(labels,label.."/")
    end
  ]])
end

---The messages the child reported at `level`, "errors" or "infos", in order.
---@param ui                            __test__.support.UI
---@param level                         "errors"|"infos"
---@return string[]
local function messages(ui, level)
  return ui:lua("return vim.tbl_map(function(value) return value.message end, " .. level .. ")")
end

---The names in the directory `path`, a directory's ending in "/", sorted.
---@param path                          string
---@return string[]
local function listing(path)
  local names = {} ---@type string[]
  for name, kind in vim.fs.dir(path) do
    names[#names + 1] = name .. (kind == "directory" and "/" or "")
  end
  table.sort(names)
  return names
end

---Refreshes the listing after the case changed the directory, until it shows `label`.
---@param ui                            __test__.support.UI
---@param label                         string
---@return nil
local function refresh(ui, label)
  ui:lua("surface:refresh()")
  ui:wait_lua("return present(...)", 8000, label .. " listed", label)
end

---Waits out a fixed window in which a Job that no action should have started would change the directory.
---@return nil
local function observe()
  vim.wait(200)
end

t:test("an action typed right after a query reads the rows of that query", function()
  local ui, path = fixture.new(t)
  -- One burst, as fast typing gives it: <CR> runs before the 64 ms filter debounce does.
  ui:rpc("nvim_input", "itwo<CR>")
  ui:wait_lua([[return vim.api.nvim_buf_get_name(0):match("Alpha%-two%.txt$") ~= nil]], 8000, "Alpha-two.txt opened")
  t.assert_eq(
    vim.uv.fs_realpath(path .. "/Alpha-two.txt"),
    vim.uv.fs_realpath(ui:lua("return vim.api.nvim_buf_get_name(0)"))
  )
end)

t:test("native create/copy/rename/delete update the current directory and editor buffers", function()
  local ui, path = fixture.new(t)
  actions(ui)
  -- The answer is relative to the cwd, which is not the listed directory.
  ui:lua([[local path=...; action("alpha.lua","c",path.."/copied.lua")]], path)
  ui:wait_lua([[return present("copied.lua") and not require("era.m.filetree.jobs").pending()]], 8000, "copy listed")
  t.assert_true(vim.uv.fs_stat(path .. "/copied.lua") ~= nil)
  ui:lua(
    [[
    local path=...
    renamed_buffer=vim.api.nvim_create_buf(true,false)
    vim.api.nvim_buf_set_name(renamed_buffer,path.."/copied.lua")
    action("copied.lua","or","renamed.lua")
  ]],
    path
  )
  ui:wait_lua(
    [[return present("renamed.lua") and not present("copied.lua") and not require("era.m.filetree.jobs").pending()]],
    8000,
    "rename listed"
  )
  t.assert_eq(fs.realpath(path .. "/renamed.lua"), ui:lua("return vim.api.nvim_buf_get_name(renamed_buffer)"))
  t.assert_nil(vim.uv.fs_stat(path .. "/copied.lua"))
  ui:lua([[action("../","a","new-dir/")]])
  ui:wait_lua(
    [[return present("new-dir") and not require("era.m.filetree.jobs").pending()]],
    8000,
    "new directory listed"
  )
  t.assert_eq("directory", vim.uv.fs_stat(path .. "/new-dir").type)
  ui:lua([[action("new-dir","od","yes")]])
  ui:wait_lua(
    [[return not present("new-dir") and not require("era.m.filetree.jobs").pending()]],
    8000,
    "deleted directory unlisted"
  )
  ui:wait_lua(
    [[return not surface._focus and select(2,surface:retrieve(picker.result.lnum_current:snapshot()))==false]],
    8000,
    "cursor settled off the parent row"
  )
  t.assert_nil(vim.uv.fs_stat(path .. "/new-dir"))
  t.assert_eq(0, ui:lua("return #errors"), vim.inspect(ui:lua("return errors")))
end)

t:test("oi shows the details of the row, oa adds it to AI, and a creates from the result window only", function()
  local ui, path = fixture.new(t)
  actions(ui)
  ui:lua([[
    shown, added = {}, {}
    require("era.m.filetree.jobs").show_info = function(resource, data)
      shown[#shown + 1] = data == surface.data and resource:path() or "another data"
      return stl.c.Future.resolve()
    end
    era.fn.add_locations_to_ai = function(locations)
      added[#added + 1] = locations[1].filepath
    end
    action("alpha.lua", "oi")
    action("alpha.lua", "oa")
  ]])
  t.assert_same({ path .. "/alpha.lua" }, ui:lua("return shown"))
  t.assert_same({ path .. "/alpha.lua" }, ui:lua("return added"))
  local function binding(keymaps, key)
    return ui:lua(
      "for _, keymap in ipairs(props."
        .. keymaps
        .. ") do if keymap.key == ... then"
        .. " return { desc = keymap.desc, modes = keymap.modes, aliases = keymap.aliases } end end",
      key
    )
  end
  -- Normal mode only, as in the Explorer.
  t.assert_same({ desc = "filetree: create", modes = { "n" } }, binding("keymaps_result", "a"))
  t.assert_same({ desc = "filetree: file info", modes = { "n" }, aliases = { "K" } }, binding("keymaps_result", "oi"))
  t.assert_nil(binding("keymaps_finder", "a"), "a edits the query in the finder")
  t.assert_eq(0, ui:lua("return #errors"))
end)

t:test("rename takes one name and refuses an existing one without asking, and delete says it is permanent", function()
  local ui, path = fixture.new(t)
  actions(ui)
  ui:lua([[action("alpha.lua","or","sub/x.lua")]])
  t.assert_same(
    { "Invalid name: path separator or control character is not allowed" },
    ui:lua("return vim.tbl_map(function(value) return value.message end, errors)")
  )
  ui:lua([[errors={}; prompts={}; action("alpha.lua","or","Alpha-two.txt")]])
  ui:wait_lua([[return #errors>0 and not require("era.m.filetree.jobs").pending()]], 8000, "rename refused")
  t.assert_eq(1, ui:lua("return #prompts"), "an existing name is refused, never confirmed")
  t.assert_eq("Target already exists or operation was skipped", ui:lua("return errors[1].message"))
  t.assert_eq("hello", vim.fn.readfile(path .. "/alpha.lua")[1])
  t.assert_eq("other", vim.fn.readfile(path .. "/Alpha-two.txt")[1])
  ui:lua([[errors={}; prompts={}; action("alpha.lua","od","n"); action("folder","od","n")]])
  t.assert_same(
    { 'Permanently delete "alpha.lua"?', 'Permanently delete "folder/"?' },
    ui:lua("return vim.tbl_map(function(options) return options.prompt end, prompts)")
  )
  t.assert_eq(0, ui:lua("return #errors"))
end)

t:test("a failed copy reports its reason without a Lua traceback", function()
  local ui, path = fixture.new(t)
  actions(ui)
  ui:lua([[local path=...; action("alpha.lua","c",path.."/Alpha-two.txt/copy.lua")]], path)
  ui:wait_lua([[return #errors>0 and not require("era.m.filetree.jobs").pending()]], 8000, "copy failed")
  t.assert_same(
    { "Target parent is not a directory: " .. path .. "/Alpha-two.txt" },
    ui:lua("return vim.tbl_map(function(value) return value.message end, errors)")
  )
end)

t:test("a Job that fails to start reports its reason once and leaves the next operation free to run", function()
  local ui, path = fixture.new(t)
  actions(ui)
  ui:lua([[
    local data=surface.data
    data.start_operation=function()
      -- Refuses once, with the traceback a native refusal carries, and gives the method back.
      data.start_operation=nil
      error("refused\nstack traceback:\n\t[C]: in function 'start_operation'",0)
    end
    action("alpha.lua","od","yes")
  ]])
  ui:wait_lua("return #errors>0", 8000, "the refusal reported")
  t.assert_same({ "refused" }, messages(ui, "errors"))
  ui:lua([[errors={}; action("alpha.lua","od","yes")]])
  ui:wait_lua(
    [[return #errors>0 or not present("alpha.lua") and not require("era.m.filetree.jobs").pending()]],
    8000,
    "deleted"
  )
  t.assert_same({}, messages(ui, "errors"))
  t.assert_nil(vim.uv.fs_stat(path .. "/alpha.lua"))
end)

t:test("a refuses a path for a name and creates nothing", function()
  local ui, path = fixture.new(t)
  actions(ui)
  local before = listing(path)
  ui:lua([[action("../","a","sub/x.lua")]])
  t.assert_same({ "Invalid name: path separator or control character is not allowed" }, messages(ui, "errors"))
  observe()
  t.assert_same(before, listing(path))
end)

t:test("an empty answer cancels create and rename, while a blank one is an invalid name", function()
  local ui, path = fixture.new(t)
  actions(ui)
  local before = listing(path)
  ui:lua([[action("alpha.lua","or",""); action("../","a","")]])
  t.assert_eq(2, ui:lua("return #prompts"))
  observe()
  t.assert_same({}, messages(ui, "errors"))
  t.assert_same(before, listing(path))
  ui:lua([[action("alpha.lua","or","  "); action("../","a"," ")]])
  t.assert_same({ "Invalid name", "Invalid name" }, messages(ui, "errors"))
  observe()
  t.assert_same(before, listing(path))
  t.assert_same({}, messages(ui, "infos"))
end)

for _, case in ipairs({
  { name = " lead.lua" },
  { name = "a\tb.lua", label = [[a\tb.lua]], unix = "Windows refuses a control character in a filename" },
  { name = "notes ", unix = "Windows drops a trailing space from a filename" },
}) do
  t:test("accepting the offered name " .. vim.inspect(case.name) .. " renames nothing", function()
    if case.unix and vim.fn.has("win32") == 1 then t.skip(case.unix) end
    local ui, path = fixture.new(t)
    actions(ui)
    vim.fn.writefile({ "x" }, path .. "/" .. case.name)
    refresh(ui, case.label or case.name)
    local before = listing(path)
    ui:lua(
      [[local label=...; action(label,"or",nil,true); pending_prompt(prompts[1].default)]],
      case.label or case.name
    )
    t.assert_eq(case.name, ui:lua("return prompts[1].default"))
    observe()
    t.assert_same(before, listing(path))
    t.assert_same({}, messages(ui, "errors"))
    t.assert_same({}, messages(ui, "infos"))
  end)
end

t:test("or renames to the name without the blanks around it", function()
  local ui, path = fixture.new(t)
  actions(ui)
  ui:lua([[action("alpha.lua","or","  spaced.lua ")]])
  ui:wait_lua(
    [[return #errors>0 or present("spaced.lua") and not require("era.m.filetree.jobs").pending()]],
    8000,
    "renamed"
  )
  t.assert_same({}, messages(ui, "errors"))
  t.assert_same({ "Alpha-two.txt", "folder/", "spaced.lua" }, listing(path))
end)

t:test("completed operations report what they made, relative to the startup cwd", function()
  local ui, path = fixture.new(t)
  actions(ui)
  -- The startup cwd that path inputs resolve against, and reports are relative to.
  ui:lua([[local path=...; dot.path.cwd=function() return path end]], path)
  ui:lua([[action("../","a","new.lua")]])
  ui:wait_lua([[return present("new.lua") and not require("era.m.filetree.jobs").pending()]], 8000, "created")
  ui:lua([[action("new.lua","or","renamed.lua")]])
  ui:wait_lua([[return present("renamed.lua") and not require("era.m.filetree.jobs").pending()]], 8000, "renamed")
  ui:lua([[action("renamed.lua","od","y")]])
  ui:wait_lua([[return not present("renamed.lua") and not require("era.m.filetree.jobs").pending()]], 8000, "deleted")
  t.assert_same({ "create: new.lua", "move: renamed.lua", "delete: renamed.lua" }, messages(ui, "infos"))
  t.assert_same({}, messages(ui, "errors"))
end)

t:test("od deletes permanently with explorer.trash on", function()
  local ui, path = fixture.new(t)
  actions(ui)
  ui:lua([[
    dot.context.explorer.trash.snapshot=function() return true end
    local Jobs=require("era.m.filetree.jobs")
    local run=Jobs.run
    kinds={}
    -- Only a deletion reaches the real Job, so a regression to trash cannot move the file into the recycle bin.
    Jobs.run=function(data,plan,overwrite)
      kinds[#kinds+1]=plan.kind
      if plan.kind~="delete" then return stl.c.Future.reject("unexpected "..tostring(plan.kind)) end
      return run(data,plan,overwrite)
    end
    action("alpha.lua","od","y")
  ]])
  ui:wait_lua(
    [[return #errors>0 or not present("alpha.lua") and not require("era.m.filetree.jobs").pending()]],
    8000,
    "deleted"
  )
  t.assert_same({ "delete" }, ui:lua("return kinds"))
  t.assert_same({}, messages(ui, "errors"))
  t.assert_nil(vim.uv.fs_stat(path .. "/alpha.lua"))
end)

t:test("od marks a directory with a slash, but not a link to one", function()
  local ui, path = fixture.new(t)
  actions(ui)
  fs.symlink(t, "folder", path .. "/dlink", { dir = true })
  refresh(ui, "dlink")
  ui:lua([[action("dlink","od","n"); action("folder","od","n")]])
  t.assert_same(
    { 'Permanently delete "dlink"?', 'Permanently delete "folder/"?' },
    ui:lua("return vim.tbl_map(function(options) return options.prompt end, prompts)")
  )
  t.assert_same({}, messages(ui, "errors"))
end)

t:test("l enters a directory and h returns to its parent, from the result window only", function()
  local ui = fixture.new(t)
  actions(ui)
  ui:lua([[action("folder", "l")]])
  ui:wait_lua([[return present("sub")]], 8000, "l entered the directory")
  ui:lua([[action("sub", "h")]])
  ui:wait_lua([[return present("alpha.lua")]], 8000, "h returned to the parent")
  local finder_keys = ui:lua([[
    local keys = {}
    for _, keymap in ipairs(props.keymaps_finder) do
      if keymap.key == "l" or keymap.key == "h" then keys[#keys + 1] = keymap.key end
    end
    return keys
  ]])
  t.assert_same({}, finder_keys, "l and h edit the query in the finder")
  t.assert_eq(0, ui:lua("return #errors"))
end)

t:test("completion preserves navigation made while the file operation was running", function()
  local ui, path = fixture.new(t)
  actions(ui)
  ui:lua(
    [[
    local path=...
    require("era.m.filetree.jobs").run=function()
      local future,resolve=stl.c.Future.new_with_resolver()
      finish_operation=resolve
      return future
    end
    action("alpha.lua","c",path.."/copy.lua")
    choose("Alpha-two.txt")
  ]],
    path
  )
  ui:wait_lua("return finish_operation~=nil", 8000, "copy started")
  ui:lua([[finish_operation({success=true,status={},items={{status="success"}}})]])
  ui:wait_lua(
    [[return not surface._focus and surface:retrieve(picker.result.lnum_current:snapshot()):info().label=="Alpha-two.txt"]],
    8000,
    "cursor kept on Alpha-two.txt"
  )
  t.assert_eq(0, ui:lua("return #errors"))
end)

t:test("parent guards, a declined overwrite, and captured resource identity survive prompts", function()
  local ui, path = fixture.new(t)
  actions(ui)
  ui:lua([[action("../","od","yes"); action("../","c","copy"); action("../","or","renamed")]])
  t.assert_eq(0, ui:lua("return #prompts"))
  t.assert_eq(3, ui:lua("return #errors"))
  -- Every prompt of the action takes the same answer, so the overwrite confirmation is declined.
  ui:lua([[local path=...; errors={}; action("alpha.lua","c",path.."/Alpha-two.txt")]], path)
  ui:wait_lua([[return #prompts==2 and not require("era.m.filetree.jobs").pending()]], 8000, "overwrite asked")
  t.assert_true(ui:lua("return prompts[2].prompt"):find("Overwrite existing target?", 1, true) ~= nil)
  t.assert_eq("other", vim.fn.readfile(path .. "/Alpha-two.txt")[1])
  t.assert_eq(0, ui:lua("return #errors"), vim.inspect(ui:lua("return errors")))
  ui:lua([[errors={}; action("alpha.lua","or",nil,true)]])
  assert(vim.uv.fs_rename(path .. "/alpha.lua", path .. "/saved.lua"))
  vim.fn.writefile({ "replacement" }, path .. "/alpha.lua")
  ui:lua([[pending_prompt("moved.lua")]])
  ui:wait_lua(
    [[return #errors>0 and not require("era.m.filetree.jobs").pending()]],
    8000,
    "move of a replaced file refused"
  )
  t.assert_nil(vim.uv.fs_stat(path .. "/moved.lua"))
  t.assert_eq("replacement", vim.fn.readfile(path .. "/alpha.lua")[1])
  t.assert_eq("hello", vim.fn.readfile(path .. "/saved.lua")[1])
end)

for _, command in ipairs({ "cd", "lcd", "tcd" }) do
  t:test(command .. " changes the base of explicit relative paths and preserves the remembered directory", function()
    local ui, path = fixture.new(t)
    vim.fn.mkdir(path .. "/other/sub", "p")
    vim.fn.writefile({ "other" }, path .. "/other/sub/only-other.txt")
    actions(ui)
    ui:lua(
      [[
      local path, command = ...
      picker:hide()
      vim.cmd[command]({args={path.."/other"},magic={file=false}})
      require("era.fn.find-explorer")("sub")
    ]],
      path,
      command
    )
    ui:wait_lua([[return present("only-other.txt")]], 8000, "relative path listed")
    t.assert_eq(
      fs.realpath(path .. "/other/sub"),
      ui:lua([[return surface.data:inspect(surface:frame():source(),surface:frame():header().root.node):path()]])
    )
    ui:lua([[picker:hide(); require("era.fn.find-explorer")()]])
    ui:wait_lua([[return present("only-other.txt")]], 8000, "remembered directory listed")
    ui:lua([[picker:hide(); require("era.fn.find-explorer")(...)]], path .. "/folder/sub")
    ui:wait_lua([[return present("deep.txt") and not present("only-other.txt")]], 8000, "absolute path listed")
    t.assert_eq(0, ui:lua("return #errors"))
  end)
end

t:run()
