--[[
  Time of day bands. A band key is "<daytype>:<band>", e.g. "wd:morning" or "we:evening". Six bands by default,
  each split into weekday (wd) and weekend (we). The edges (hour of the day) can be changed in the settings.
]]
local B = {}

B.DEFAULT = {
  { id = "night", name = "Night", from = 0 }, { id = "early", name = "Early", from = 5 }, { id = "morning", name = "Morning", from = 7 },
  { id = "afternoon", name = "Afternoon", from = 12 }, { id = "evening", name = "Evening", from = 17 }, { id = "late", name = "Late", from = 22 },
}
B.DAYS = { { id = "wd", name = "Weekdays" }, { id = "we", name = "Weekends" } }

--- edges: list of { id, name, from } in order (from = hour 0-23). Returns the band key for time t.
function B.key(t, edges)
  edges = edges or B.DEFAULT
  local d = os.date("*t", t)
  local h = d.hour + d.min / 60
  local band = edges[1].id
  for _, e in ipairs(edges) do if h >= e.from then band = e.id end end
  local we = d.wday == 1 or d.wday == 7   -- Sunday, Saturday
  return (we and "we:" or "wd:") .. band
end

--- every band key, weekdays first
function B.all(edges)
  local out = {}
  for _, dt in ipairs(B.DAYS) do for _, e in ipairs(edges or B.DEFAULT) do out[#out + 1] = dt.id .. ":" .. e.id end end
  return out
end

--- "Weekday mornings"
function B.label(key, edges)
  local dt, id = tostring(key):match("^(%a+):(.+)$")
  local name = id
  for _, e in ipairs(edges or B.DEFAULT) do if e.id == id then name = e.name end end
  return (dt == "we" and "Weekend " or "Weekday ") .. name:lower()
end

--- check edges from the settings page; returns edges or nil, error
function B.clean(raw)
  if type(raw) ~= "table" or #raw < 2 or #raw > 8 then return nil, "Between 2 and 8 bands" end
  local out, last = {}, -1
  for i, e in ipairs(raw) do
    local from = tonumber(e.from)
    if not from or from < 0 or from > 23 or from ~= math.floor(from) then return nil, "Band start hours are whole hours from 0 to 23" end
    if i == 1 and from ~= 0 then return nil, "The first band starts at 0:00" end
    if from <= last then return nil, "Bands must start in order" end
    local id = tostring(e.id or ""):match("^[%w_]+$") and tostring(e.id) or ("b" .. i)
    out[#out + 1] = { id = id, name = tostring(e.name or id):sub(1, 20), from = from }
    last = from
  end
  return out
end

return B
