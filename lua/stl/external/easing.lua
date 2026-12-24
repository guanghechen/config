-- https://github.com/EmmanuelOga/easing/blob/7944abdee5997b8d4e1cfc5d5522967ccfd86e32/lib/easing.lua

-- Adapted from
-- Tweener's easing functions (Penner's Easing Equations)
-- and http://code.google.com/p/tweener/ (jstweener javascript version)
--

-- Penner's Easing Equations: BSD License, Copyright © 2001 Robert Penner; see licenses/easing.txt.

-- For all easing functions:
-- t = elapsed time
-- b = begin
-- c = change == ending - beginning
-- d = duration (total time)

local function outQuad(t, b, c, d)
  t = t / d
  return -c * t * (t - 2) + b
end

---@class stl.external.easing
local M = {
  outQuad = outQuad,
}

return M
