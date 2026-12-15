local Trace = require("__test__.specs.era.keystroke.cmp._support.behavior_trace")
local t = require("__test__.support.harness").new()

Trace.check(t, require("__test__.specs.era.keystroke.cmp._fixtures.behavior.cmdline"))

t:run()
