-- tiny test helpers: T.ok(cond, msg), T.eq(a, b, msg); return T.n at the end of a test file
local T = { n = 0 }
function T.ok(c, msg) T.n = T.n + 1; if not c then error((msg or "check failed") .. "\n" .. debug.traceback(), 2) end end
function T.eq(a, b, msg) T.n = T.n + 1; if a ~= b then error(string.format("%s: expected %s, got %s", msg or "values differ", tostring(b), tostring(a)) .. "\n" .. debug.traceback(), 2) end end
function T.has(list, pred, msg)
  T.n = T.n + 1
  for _, x in ipairs(list or {}) do if pred(x) then return x end end
  error((msg or "no matching item") .. "\n" .. debug.traceback(), 2)
end
return T
