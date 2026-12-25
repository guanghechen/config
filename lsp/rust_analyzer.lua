-- Upstream reference: https://github.com/neovim/nvim-lspconfig/blob/ac062d0d01c019c0dbdb798968f3e5d8b35c3853/lsp/rust_analyzer.lua
-- Derived from nvim-lspconfig (Apache-2.0); license in licenses/nvim-lspconfig.txt.
-- https://github.com/neovim/nvim-lspconfig/blob/master/doc/configs.md#rust_analyzer

local __module_name__ = "lsp.rust_analyzer" ---@type string

local function reload_workspace(bufnr)
  local clients = vim.lsp.get_clients({ bufnr = bufnr, name = "rust_analyzer" })
  for _, client in ipairs(clients) do
    stl.reporter.info({
      from = __module_name__,
      subject = "reload_workspace",
      message = "Reloading Cargo workspace",
    })
    ---@diagnostic disable-next-line:param-type-mismatch
    client:request("rust-analyzer/reloadWorkspace", nil, function(err)
      if err then error(tostring(err)) end
      stl.reporter.info({
        from = __module_name__,
        subject = "reload_workspace",
        message = "Cargo workspace reloaded",
      })
    end, 0)
  end
end

---@param fname                         string
---@return string|nil
local function is_library(fname)
  local user_home = stl.env.HOME_USER
  local cargo_home = os.getenv("CARGO_HOME") or dot.path.join(user_home, ".cargo")

  local registry = dot.path.join(cargo_home, "registry/src")
  local git_registry = dot.path.join(cargo_home, "git/checkouts")
  local rustup_home = os.getenv("RUSTUP_HOME") or dot.path.join(user_home, ".rustup")
  local toolchains = dot.path.join(rustup_home, "toolchains")

  local cargo = vim.tbl_get(vim.lsp.config.rust_analyzer, "settings", "rust-analyzer", "cargo") or {}
  local sysroot_src = cargo.sysrootSrc
  if type(sysroot_src) ~= "string" and type(cargo.sysroot) == "string" then
    sysroot_src = dot.path.join(cargo.sysroot, "lib/rustlib/src/rust/library")
  end
  local library_paths = { toolchains, registry, git_registry } ---@type string[]
  if type(sysroot_src) == "string" then library_paths[#library_paths + 1] = dot.path.normalize(sysroot_src, false) end

  local normalized_fname = dot.path.normalize(fname, false)
  for _, item in ipairs(library_paths) do
    if yoz.path.is_descendant(item, normalized_fname) then
      local clients = vim.lsp.get_clients({ name = "rust_analyzer" })
      return #clients > 0 and clients[#clients].config.root_dir or nil
    end
  end
end

-- The workspace root of each crate directory Cargo reported. Asking again would start `cargo metadata` for every file
-- opened in the crate. A changed workspace membership made outside Neovim needs a restart.
local workspace_roots = {} ---@type table<string, string>

-- A saved Cargo.toml can move a crate into or out of a workspace: the next file opened asks Cargo again.
vim.api.nvim_create_autocmd("BufWritePost", {
  group = vim.api.nvim_create_augroup("lsp.rust_analyzer.workspace_roots", { clear = true }),
  pattern = "Cargo.toml",
  callback = function()
    workspace_roots = {}
  end,
})

---@param bufnr                         integer
---@param on_dir                        fun(rootdir: string|nil)
---@return nil
local function root_dir(bufnr, on_dir)
  local fname = vim.api.nvim_buf_get_name(bufnr)
  local reused_dir = is_library(fname)
  if reused_dir then
    on_dir(reused_dir)
    return
  end

  local cargo_crate_dir = vim.fs.root(fname, { "Cargo.toml" })
  local cargo_workspace_root

  if cargo_crate_dir == nil then
    on_dir(vim.fs.root(fname, { "rust-project.json", ".git" }))
    return
  end

  local known_root = workspace_roots[cargo_crate_dir] ---@type string|nil
  if known_root ~= nil then
    on_dir(known_root)
    return
  end

  if vim.fn.executable("cargo") ~= 1 then
    stl.reporter.warn({
      from = __module_name__,
      subject = "root_dir",
      message = "cargo executable not found.",
    })
    return
  end

  local cmd = {
    "cargo",
    "metadata",
    "--no-deps",
    "--format-version",
    "1",
    "--manifest-path",
    cargo_crate_dir .. "/Cargo.toml",
  }

  -- Opening a file should not install the toolchain pinned by rust-toolchain.toml.
  vim.system(cmd, { text = true, env = { RUSTUP_AUTO_INSTALL = "0" } }, function(output)
    vim.schedule(function()
      if output.code == 0 then
        if output.stdout then
          local result = vim.json.decode(output.stdout, {
            luanil = {
              object = true,
              array = true,
            },
          })
          local workspace_root = result["workspace_root"] ---@type unknown
          if workspace_root ~= "" and type(workspace_root) == "string" then
            cargo_workspace_root = dot.path.normalize(workspace_root, false)
          end
        end

        workspace_roots[cargo_crate_dir] = cargo_workspace_root or cargo_crate_dir
        on_dir(workspace_roots[cargo_crate_dir])
      else
        stl.reporter.error({
          from = __module_name__,
          subject = "root_dir",
          message = "Failed to run cargo metadata.",
          details = {
            cmd = table.concat(cmd, " "),
            code = output.code,
            stderr = output.stderr,
          },
        })
      end
    end)
  end)
end

---@param params                        lsp.InitializeParams
---@param config                        table
---@return nil
local function before_init(params, config)
  -- See https://github.com/rust-lang/rust-analyzer/blob/eb5da56d839ae0a9e9f50774fa3eb78eb0964550/docs/dev/lsp-extensions.md?plain=1#L26
  if config.settings and config.settings["rust-analyzer"] then
    params.initializationOptions = config.settings["rust-analyzer"]
  end

  ---@param command table{ title: string, command: string, arguments: any[] }
  vim.lsp.commands["rust-analyzer.runSingle"] = function(command)
    local r = command.arguments[1]
    local cmd = { "cargo", unpack(r.args.cargoArgs) }
    if r.args.executableArgs and #r.args.executableArgs > 0 then
      vim.list_extend(cmd, { "--", unpack(r.args.executableArgs) })
    end

    -- A runnable may keep running, such as a server; report once it exits instead of blocking the editor.
    vim.system(cmd, { cwd = r.args.cwd, env = r.args.environment }, function(result)
      vim.schedule(function()
        if result.code == 0 then
          stl.reporter.info({
            from = __module_name__,
            subject = "runSingle",
            message = vim.trim(result.stdout or "Command completed."),
          })
        else
          stl.reporter.error({
            from = __module_name__,
            subject = "runSingle",
            message = "Command failed.",
            details = {
              cmd = table.concat(cmd, " "),
              code = result.code,
              stderr = result.stderr,
            },
          })
        end
      end)
    end)
  end
end

---@param client                        vim.lsp.Client
---@param bufnr                         integer
local function on_attach(client, bufnr)
  era.m.lsp.event.on_attach(client, bufnr)

  vim.api.nvim_buf_create_user_command(bufnr, "LspCargoReload", function()
    reload_workspace(bufnr)
  end, { desc = "Reload current cargo workspace" })
end

local quiescent = {} ---@type table<integer, boolean>

-- rust-analyzer asks for a refresh as it starts indexing and answers the requests that follow with ContentModified
-- once it is done, which Neovim drops without asking again; ask again when it reports being ready.
---@param _                             lsp.ResponseError?
---@param result                        { quiescent: boolean }
---@param ctx                           lsp.HandlerContext
---@return nil
local function on_server_status(_, result, ctx)
  if result.quiescent and not quiescent[ctx.client_id] then
    vim.lsp.handlers["workspace/inlayHint/refresh"](nil, nil, ctx)
  end
  quiescent[ctx.client_id] = result.quiescent
end

local capabilities = era.m.lsp.event.get_capabilities()
local experimental = type(capabilities.experimental) == "table" and capabilities.experimental or {} ---@cast experimental table
experimental.serverStatusNotification = true
-- rust-analyzer reads `ClientCommandOptions` (`{ commands }`) and sends only the lenses whose command the client runs.
-- Only runSingle has a handler here, so the references, implementations and debug lenses stay off.
experimental.commands = { commands = { "rust-analyzer.runSingle" } }
capabilities.experimental = experimental

---@type vim.lsp.Config
return {
  capabilities = capabilities,
  cmd = { "rust-analyzer" },
  filetypes = { "rust" },
  settings = {
    ["rust-analyzer"] = {
      check = {
        command = "clippy",
      },
      completion = {
        privateEditable = {
          enable = true,
        },
      },
      diagnostics = {
        enable = true,
      },
      imports = {
        merge = {
          blob = false,
        },
      },
      lens = {
        debug = { enable = true },
        enable = true,
        implementations = { enable = true },
        references = {
          adt = { enable = true },
          enumVariant = { enable = true },
          method = { enable = true },
          trait = { enable = true },
        },
        run = { enable = true },
        updateTest = { enable = true },
      },
      procMacro = {
        enable = true,
      },
    },
  },
  root_dir = root_dir,
  before_init = before_init,
  on_attach = on_attach,
  handlers = {
    ["experimental/serverStatus"] = on_server_status,
  },
}
