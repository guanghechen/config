local fs = require("__test__.support.fs")
local harness = require("__test__.support.harness")
local support = require("__test__.specs.era.m.image._support.image")

local t = harness.new()

local requests = {} ---@type table[]
local bin = support.with_conversion(t, function(opts)
  requests[#requests + 1] = opts
end)
-- Identification runs this `magick`, so the suite needs no ImageMagick.
support.executable(bin, "magick", { "#!/bin/sh", "echo 'PNG 4x2 96x96'" })
-- yui's terminal reads no files: images go within the sequences.
t:patch_table(package.loaded, "era.m.image.env", { name = "yui", direct = true, remote = false, supported = true })

t:test("a terminal that reads no files gets the PNG within the sequences, in chunks", function()
  support.require_tool_doubles(t)
  local Image = require("era.m.image.image")
  local file = t:tempdir() .. "/large.png" ---@type string
  -- A PNG header and enough after it that its base64 takes more than one chunk.
  support.write_png(file, 4, 2, 6000)
  local img = Image.new(file)
  t.wait_until(function()
    return img.sent == true
  end, 5000, "image sent")

  local first = nil ---@type integer|nil
  for index, request in ipairs(requests) do
    if request.t == "d" and request.i == img.id then
      first = index
      break
    end
  end
  t.assert_true(first ~= nil, "sent within the sequences")
  t.assert_eq(100, requests[first].f, "as PNG")
  local chunks = {} ---@type string[]
  for index = first, #requests do
    local request = requests[index]
    if index > first then
      t.assert_nil(request.t, "a later chunk has no keys but m")
      t.assert_nil(request.i, "a later chunk has no keys but m")
    end
    t.assert_true(#request.data <= 4096, "a chunk of at most 4096 bytes")
    chunks[#chunks + 1] = request.data
    if request.m == 0 then
      break
    end
    t.assert_eq(1, request.m, "more follows")
  end
  t.assert_true(#chunks > 1, "more than one chunk")
  t.assert_eq(0, requests[first + #chunks - 1].m, "the last chunk ends it")
  t.assert_eq(fs.read(img.file), vim.base64.decode(table.concat(chunks)), "the whole file")
  t.assert_true(not vim.tbl_contains(requests, function(request)
    return request.t == "f"
  end, { predicate = true }), "no path is sent")
end)

t:run()
