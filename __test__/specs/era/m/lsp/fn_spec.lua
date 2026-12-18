local bootstrap = require("__test__.support.bootstrap")
local fs = require("__test__.support.fs")
local harness = require("__test__.support.harness")

local t = harness.new()

bootstrap.with_global(t, "stl", {
  env = {
    HOME_NVIM_DATA = "/__nvim_test_data__",
    PATH_SEP = "/",
    IS_HEADLESS = true,
  },
})
bootstrap.with_global(t, "yoz", {
  path = {
    is_exist = function(filepath)
      return vim.uv.fs_stat(filepath) ~= nil
    end,
  },
})

local mason_loads = 0 ---@type integer
t:patch_table(package.preload, "mason", function()
  mason_loads = mason_loads + 1
  return {}
end)
t:patch_table(package.loaded, "mason", nil)

local Fn = require("era.m.lsp.fn")

t:test("locate_lsp_root: searches from the target file and accepts directory markers", function()
  local root = t:tempdir()
  local repo_a = root .. "/repo-a" ---@type string
  local repo_b = root .. "/repo-b" ---@type string
  vim.fn.mkdir(repo_a, "p")
  vim.fn.mkdir(repo_b .. "/src", "p")
  vim.fn.mkdir(repo_b .. "/.git", "p")
  vim.fn.writefile({}, repo_a .. "/package.json")
  vim.fn.writefile({}, repo_b .. "/src/app.ts")

  local rootdir, marker = Fn.locate_lsp_root(repo_b .. "/src/app.ts", { "package.json", ".git" })

  t.assert_eq(repo_b, rootdir, "target repo root")
  t.assert_eq(repo_b .. "/.git", marker, "directory marker")
end)

t:test("locate_lsp_root: preserves the search root for nested markers", function()
  local root = t:tempdir()
  vim.fn.mkdir(root .. "/theme/static_src", "p")
  vim.fn.mkdir(root .. "/src", "p")
  vim.fn.writefile({}, root .. "/theme/static_src/tailwind.config.js")
  vim.fn.writefile({}, root .. "/src/app.css")

  local rootdir, marker = Fn.locate_lsp_root(root .. "/src/app.css", { "theme/static_src/tailwind.config.js" })

  t.assert_eq(root, rootdir, "project root")
  t.assert_eq(root .. "/theme/static_src/tailwind.config.js", marker, "nested marker")
end)

t:test("non-executable package binaries do not shadow a working ancestor binary", function()
  if vim.fn.has("win32") == 1 then
    t.skip("needs Unix executable permissions")
  end
  local root = t:tempdir()
  local binpath = root .. "/node_modules/.bin/biome"
  fs.write(binpath, { "#!/bin/sh" })
  fs.write(root .. "/src/node_modules/.bin/biome", { "" })
  assert(vim.uv.fs_chmod(binpath, 493))
  t.assert_eq(binpath, Fn.locate_node_bin(root .. "/src", "biome"), "executable ancestor")
end)

t:test("locate_js_project_root: keeps Node and Deno roots mutually exclusive", function()
  local root = t:tempdir()
  local node = root .. "/node" ---@type string
  local deno = root .. "/deno" ---@type string
  local node_outer = root .. "/node-outer" ---@type string
  local deno_inner = node_outer .. "/packages/deno" ---@type string
  local deno_outer = root .. "/deno-outer" ---@type string
  local node_inner = deno_outer .. "/packages/node" ---@type string
  local deno_config_outer = root .. "/deno-config-outer" ---@type string
  local deno_jsonc_inner = deno_config_outer .. "/packages/deno" ---@type string
  local mixed_config = root .. "/mixed-config" ---@type string
  local mixed_lock = root .. "/mixed-lock" ---@type string
  local standalone = root .. "/standalone" ---@type string

  for _, dirpath in ipairs({
    node,
    deno,
    deno_inner,
    node_inner,
    deno_jsonc_inner,
    mixed_config,
    mixed_lock,
    standalone,
  }) do
    vim.fn.mkdir(dirpath .. "/src", "p")
    vim.fn.writefile({}, dirpath .. "/src/index.ts")
  end
  vim.fn.writefile({}, node .. "/package-lock.json")
  vim.fn.writefile({}, deno .. "/deno.json")
  vim.fn.writefile({}, node_outer .. "/package-lock.json")
  vim.fn.writefile({}, deno_inner .. "/deno.json")
  vim.fn.writefile({}, deno_outer .. "/deno.json")
  vim.fn.writefile({}, node_inner .. "/package-lock.json")
  vim.fn.writefile({}, deno_config_outer .. "/deno.json")
  vim.fn.writefile({}, deno_jsonc_inner .. "/deno.jsonc")
  vim.fn.writefile({}, deno_jsonc_inner .. "/package-lock.json")
  vim.fn.writefile({}, mixed_config .. "/package-lock.json")
  vim.fn.writefile({}, mixed_config .. "/deno.json")
  vim.fn.writefile({}, mixed_lock .. "/package-lock.json")
  vim.fn.writefile({}, mixed_lock .. "/deno.lock")

  local rootdir, project_type = Fn.locate_js_project_root(node .. "/src/index.ts")
  t.assert_eq(node, rootdir, "Node root")
  t.assert_eq("node", project_type, "Node project type")

  rootdir, project_type = Fn.locate_js_project_root(deno .. "/src/index.ts")
  t.assert_eq(deno, rootdir, "Deno root")
  t.assert_eq("deno", project_type, "Deno project type")

  rootdir, project_type = Fn.locate_js_project_root(deno_inner .. "/src/index.ts")
  t.assert_eq(deno_inner, rootdir, "nested Deno root")
  t.assert_eq("deno", project_type, "nested Deno project type")

  rootdir, project_type = Fn.locate_js_project_root(node_inner .. "/src/index.ts")
  t.assert_eq(node_inner, rootdir, "nested Node root")
  t.assert_eq("node", project_type, "nested Node project type")

  rootdir, project_type = Fn.locate_js_project_root(deno_jsonc_inner .. "/src/index.ts")
  t.assert_eq(deno_jsonc_inner, rootdir, "nested deno.jsonc root")
  t.assert_eq("deno", project_type, "nested deno.jsonc project type")

  rootdir, project_type = Fn.locate_js_project_root(mixed_config .. "/src/index.ts")
  t.assert_eq(mixed_config, rootdir, "same-level Deno config root")
  t.assert_eq("deno", project_type, "Deno config precedence")

  rootdir, project_type = Fn.locate_js_project_root(mixed_lock .. "/src/index.ts")
  t.assert_eq(mixed_lock, rootdir, "same-level Node root")
  t.assert_eq("node", project_type, "Node lock precedence")

  rootdir, project_type = Fn.locate_js_project_root(standalone .. "/src/index.ts")
  t.assert_nil(rootdir, "standalone root")
  t.assert_eq("node", project_type, "standalone project type")
end)

t:test("locate_mason_pkg_path: resolves the conventional path without loading Mason", function()
  local filepath = Fn.locate_mason_pkg_path("vtsls", "node_modules/@vtsls/language-server", true)

  t.assert_eq("/__nvim_test_data__/mason/packages/vtsls/node_modules/@vtsls/language-server", filepath, "package path")
  t.assert_eq(0, mason_loads, "Mason load count")
end)

t:test("locate_js_project_root: preserves nearest-marker and same-directory precedence", function()
  local root = t:tempdir()
  local dirs = { root .. "/one", root .. "/one/two", root .. "/one/two/three" }
  vim.fn.mkdir(dirs[3], "p")
  for node_depth = 0, 3 do
    for config_depth = 0, 3 do
      for lock_depth = 0, 3 do
        local markers = {}
        if node_depth > 0 then
          markers[#markers + 1] = dirs[node_depth] .. "/pnpm-lock.yaml"
        end
        if config_depth > 0 then
          markers[#markers + 1] = dirs[config_depth] .. "/deno.jsonc"
        end
        if lock_depth > 0 then
          markers[#markers + 1] = dirs[lock_depth] .. "/deno.lock"
        end
        for _, filepath in ipairs(markers) do
          vim.fn.writefile({}, filepath)
        end

        local expected_depth, expected_type = 0, "node"
        if config_depth > 0 and config_depth >= node_depth and config_depth >= lock_depth then
          expected_depth, expected_type = config_depth, "deno"
        elseif node_depth > 0 and node_depth >= lock_depth then
          expected_depth = node_depth
        elseif lock_depth > 0 then
          expected_depth, expected_type = lock_depth, "deno"
        end
        local rootdir, project_type = Fn.locate_js_project_root(dirs[3] .. "/main.ts")
        t.assert_eq(dirs[expected_depth], rootdir, "nearest project marker")
        t.assert_eq(expected_type, project_type, "project kind")
        for _, filepath in ipairs(markers) do
          assert(vim.uv.fs_unlink(filepath))
        end
      end
    end
  end
end)

t:test("restart_server: restarts through :lsp restart instead of editing the buffer again", function()
  bootstrap.with_reporter(t)
  local commands = {} ---@type string[]
  t:patch_table(vim, "cmd", function(command)
    commands[#commands + 1] = command
  end)

  Fn.restart_server()
  -- A deferred `:edit` would follow within this window.
  vim.wait(150)

  t.assert_same({ "lsp restart" }, commands, "commands")
end)

t:run()
