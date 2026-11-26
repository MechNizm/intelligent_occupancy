--[[
  Saved documents (settings, floorplan): every save goes to two places, as the FoxESS driver learned in v0.1.60
  (a persist value alone came back as defaults after a reboot):
    the "<name>" persist value (+ "<name>_saved_at"), kept with the Control4 project, and
    "<name>.json" in the driver's own storage on the controller, { saved_at = , data = }.
  At start-up the newer copy that can be read wins. When a copy exists but neither can be read, load() says so
  (info.unreadable) and the caller must not save defaults over it.
]]
local IO = require("lib.c4io")
local J = require("lib.json")

local St = {}

--- Save obj under name. Returns true when the file copy was written too (the persist copy always is).
function St.save(name, obj, t)
  local text = J.encode(obj)
  IO.persist_set(name, text)
  IO.persist_set(name .. "_saved_at", tostring(t))
  return IO.file_write(name .. ".json", '{"saved_at":' .. string.format("%d", math.floor(tonumber(t) or 0)) .. ',"data":' .. text .. "}")
end

--- Load name. Returns data (or nil), info { src = "file" | "project" | nil, saved_at, unreadable = true | nil }
function St.load(name)
  local raw_p, raw_f = IO.persist_get(name), IO.file_read(name .. ".json")
  local from_p = type(raw_p) == "string" and raw_p ~= "" and J.decode(raw_p) or nil
  if type(from_p) ~= "table" then from_p = nil end
  local t_p = tonumber(IO.persist_get(name .. "_saved_at") or "") or 0
  local wrap = type(raw_f) == "string" and raw_f ~= "" and J.decode(raw_f) or nil
  local from_f = type(wrap) == "table" and type(wrap.data) == "table" and wrap.data or nil
  local t_f = type(wrap) == "table" and tonumber(wrap.saved_at) or 0
  if from_f and (not from_p or t_f >= t_p) then return from_f, { src = "file", saved_at = t_f } end
  if from_p then return from_p, { src = "project", saved_at = t_p } end
  local had = (type(raw_p) == "string" and raw_p ~= "") or (type(raw_f) == "string" and raw_f:match("%S") ~= nil)
  return nil, { unreadable = had or nil }
end

--- Remove both copies (used by restore before writing the restored copy, and by tests).
function St.clear(name)
  IO.persist_set(name, "")
  IO.persist_set(name .. "_saved_at", "")
  IO.file_write(name .. ".json", "")
end

--- Objects merge, arrays and plain values replace (CLAUDE.md 5).
local function is_list(t) return getmetatable(t) ~= nil and getmetatable(t).__jsontype == "array" end
function St.merge(base, over)
  if type(over) ~= "table" then return base end
  for k, v in pairs(over) do
    if type(v) == "table" and not is_list(v) and type(base[k]) == "table" and not is_list(base[k]) then St.merge(base[k], v)
    else base[k] = v end
  end
  return base
end

return St
