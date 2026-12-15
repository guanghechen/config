---@diagnostic disable-next-line: unused-local
local __module_name__ = "__test__.specs.ark._fixtures.bootstrap.env" ---@type string

-- Writes the environment variables named by the arguments, as this process inherited them, as a JSON object.
local values = {} ---@type table<string, string>
for _, name in ipairs(arg) do
  values[name] = os.getenv(name)
end
io.stdout:write(vim.json.encode(values))
