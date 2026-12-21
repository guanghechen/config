local harness = require("__test__.support.harness")

local t = harness.new()

---Loads a fresh `era.m.image.env` outside tmux, in a terminal of which only the variables `env` sets hold.
---@param env                           table<string, boolean>
---@return era.m.image.env
local function load_env(env)
  local defaults = { IS_GHOSTTY = false, IS_KITTY = false, IS_TMUX = false, IS_YUI = false }
  t:patch_global("stl", { env = vim.tbl_extend("keep", env, defaults) })
  return assert(loadfile("lua/era/m/image/env.lua"))()
end

local scenarios = {
  {
    name = "yui's terminal under Ghostty's inherited variables gets images within the sequences",
    env = { IS_YUI = true, IS_GHOSTTY = true },
    terminal = "yui",
    direct = true,
  },
  {
    name = "yui's terminal under kitty's inherited variables gets images within the sequences",
    env = { IS_YUI = true, IS_KITTY = true },
    terminal = "yui",
    direct = true,
  },
  { name = "Ghostty reads the files of images", env = { IS_GHOSTTY = true }, terminal = "ghostty", direct = false },
  { name = "kitty reads the files of images", env = { IS_KITTY = true }, terminal = "kitty", direct = false },
}

for _, scenario in ipairs(scenarios) do
  t:test(scenario.name, function()
    local env = load_env(scenario.env)
    t.assert_eq(scenario.terminal, env.name, "terminal")
    t.assert_eq(scenario.direct, env.direct, "direct")
    t.assert_true(env.supported, "supported")
  end)
end

t:run()
