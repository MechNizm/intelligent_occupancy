--[[
  Automatic control on / off: for the whole home and for each room, from keypads, programming, the Setup page,
  the companion Navigator button driver, and a schedule.

  A room is under automatic control when the whole home is enabled AND the room is enabled. Learning goes on
  either way; a disabled room is left alone (Shadow mode doesn't score what it would have done there, and Auto
  mode, when it comes, won't touch it).

  Settings (settings.control, saved with the settings):
    enabled  = true / false                  the whole home
    rooms    = { [room id] = false }         rooms switched off (missing = on)
    changed_at = <t>                         the last change by hand (keypad, programming, a page); the schedule
                                             only catches up on what it missed (a reboot) after that time
    leds     = { enabled, disabled, home_off, off }   keypad LED colours, "rrggbb" (the Composer colour properties)
    schedule = [ { id, on, time = "HH:MM", days = [7 booleans, Sunday first], action = enable|disable,
                   target = "home" | "rooms", rooms = [room ids] } ]

  Keypad buttons (keypad Button Link connections, as in Control4's Security Light driver): each has an Enable,
  a Disable and a Toggle connection. The whole home's are fixed in driver.xml (500 to 502); each room's are
  added by the driver (C4:AddDynamicBinding) from 1000, three per room, kept by room id so renaming and
  reordering rooms keeps them.
]]
local J = require("lib.json")

local C = {}

C.HOME_BINDINGS = { enable = 500, disable = 501, toggle = 502 }
C.ROOM_BASE = 1000
C.ROOM_MAX = 250
C.KINDS = { "enable", "disable", "toggle" }
C.SCHEDULE_MAX = 60
C.LEDS = { enabled = "00c800", disabled = "c80000", home_off = "c87800", off = "000000" }

function C.default()
  return { enabled = true, rooms = {}, changed_at = 0, leds = { enabled = C.LEDS.enabled, disabled = C.LEDS.disabled, home_off = C.LEDS.home_off, off = C.LEDS.off },
    schedule = J.array({}) }
end

--- is this room under automatic control? Returns on, and why not: "room" (switched off itself) or "home"
--- (on itself, but the whole home is off)
function C.room_on(cfg, id)
  if (cfg.rooms or {})[id] == false then return false, "room" end
  if cfg.enabled == false then return false, "home" end
  return true
end

--- "0,200,0" (a Composer colour property) or "#00c800" or "00c800" -> "00c800"; nil when unreadable
function C.hex(v)
  v = tostring(v or "")
  local r, g, b = v:match("^%s*(%d+)%s*,%s*(%d+)%s*,%s*(%d+)%s*$")
  if r then
    local function c(x) x = math.max(0, math.min(255, tonumber(x))); return string.format("%02x", x) end
    return c(r) .. c(g) .. c(b)
  end
  local h = v:match("^#?(%x%x%x%x%x%x)$")
  return h and h:lower() or nil
end
--- "00c800" -> "0,200,0" (for the Composer property)
function C.rgb(h)
  h = C.hex(h) or "000000"
  return string.format("%d,%d,%d", tonumber(h:sub(1, 2), 16), tonumber(h:sub(3, 4), 16), tonumber(h:sub(5, 6), 16))
end

local function hhmm(v)
  local h, m = tostring(v or ""):match("^(%d%d?):(%d%d)$")
  h, m = tonumber(h), tonumber(m)
  if not h or h > 23 or m > 59 then return nil end
  return string.format("%02d:%02d", h, m), h, m
end

--- check the schedule from a page; rooms: { [id] = true } rooms on the plan. Returns the list or nil, error
function C.clean_schedule(list, rooms)
  if type(list) ~= "table" then return nil, "Unreadable schedule" end
  local out, seen = J.array({}), {}
  for i, e in ipairs(list) do
    if type(e) ~= "table" then return nil, "Unreadable schedule entry " .. i end
    if #out >= C.SCHEDULE_MAX then return nil, "At most " .. C.SCHEDULE_MAX .. " schedule entries" end
    local id = tostring(e.id or "")
    if not id:match("^[%w_%-]+$") or #id > 32 or seen[id] then return nil, "Schedule entry " .. i .. " has no id of its own" end
    seen[id] = true
    local t = hhmm(e.time)
    if not t then return nil, "Schedule entry " .. i .. ": the time must be HH:MM" end
    if e.action ~= "enable" and e.action ~= "disable" then return nil, "Schedule entry " .. i .. ": enable or disable?" end
    local days = J.array({})
    local any = false
    for d = 1, 7 do days[d] = type(e.days) == "table" and e.days[d] == true; any = any or days[d] end
    if not any then return nil, "Schedule entry " .. i .. " runs on no day" end
    local target = e.target == "rooms" and "rooms" or "home"
    local rs = J.array({})
    if target == "rooms" then
      for _, r in ipairs(type(e.rooms) == "table" and e.rooms or {}) do if rooms[tostring(r)] then rs[#rs + 1] = tostring(r) end end
      if #rs == 0 then return nil, "Schedule entry " .. i .. " has no rooms" end
    end
    out[#out + 1] = { id = id, on = e.on ~= false, time = t, days = days, action = e.action, target = target, rooms = rs }
  end
  return out
end

--- when an entry runs on the day of t (local time): a time, or nil if not that day
local function at_on_day(e, t)
  local d = os.date("*t", t)
  if not e.days[d.wday] then return nil end
  local _, h, m = hhmm(e.time)
  return os.time({ year = d.year, month = d.month, day = d.day, hour = h, min = m, sec = 0 })
end

--- the entries due in (from, to], oldest first: { { entry, t } }. At most a day back.
function C.due(schedule, from, to)
  from = math.max(from, to - 86400)
  local out = {}
  for _, e in ipairs(schedule or {}) do
    if e.on then
      for day = -1, 0 do
        local t = at_on_day(e, to + day * 86400)
        if t and t > from and t <= to then out[#out + 1] = { entry = e, t = t } end
      end
    end
  end
  table.sort(out, function(a, b) if a.t ~= b.t then return a.t < b.t end return a.entry.id < b.entry.id end)
  return out
end

--- the next time an entry runs after t (within a week), or nil
function C.next_run(e, t)
  if not e.on then return nil end
  for day = 0, 7 do
    local x = at_on_day(e, t + day * 86400)
    if x and x > t then return x end
  end
  return nil
end

--- apply a schedule entry (or any change) to cfg: action enable|disable, target "home" or a list of room ids.
--- Returns the list of what changed: { "home" } and / or room ids
function C.set(cfg, on, target)
  local changed = {}
  if target == "home" then
    if (cfg.enabled ~= false) ~= on then cfg.enabled = on; changed[#changed + 1] = "home" end
  else
    cfg.rooms = cfg.rooms or {}
    for _, id in ipairs(target) do
      local was = cfg.rooms[id] ~= false
      if was ~= on then
        if on then cfg.rooms[id] = nil else cfg.rooms[id] = false end
        changed[#changed + 1] = id
      end
    end
  end
  return changed
end

--- the keypad binding ids for each room, kept by room id: known = { [room id] = slot, _next = n }.
--- Returns { [room id] = { enable, disable, toggle } }, and the rooms whose slots are gone ({ [id] = slot })
function C.slots(known, room_ids)
  local want, gone, out = {}, {}, {}
  for _, id in ipairs(room_ids) do want[id] = true end
  for id, slot in pairs(known) do if id ~= "_next" and not want[id] then gone[id] = slot; known[id] = nil end end
  local nxt = tonumber(known._next) or 0
  local used = {}
  for id, slot in pairs(known) do if id ~= "_next" then used[slot] = true end end
  for _, id in ipairs(room_ids) do
    if not known[id] then
      -- the lowest free slot (a removed room's slot is reused once its bindings are gone)
      local s = 0
      while used[s] do s = s + 1 end
      if s < C.ROOM_MAX then known[id] = s; used[s] = true; if s >= nxt then nxt = s + 1 end end
    end
    local s = known[id]
    if s then out[id] = { enable = C.ROOM_BASE + s * 3, disable = C.ROOM_BASE + s * 3 + 1, toggle = C.ROOM_BASE + s * 3 + 2 } end
  end
  known._next = nxt
  return out, gone
end

--- which room (or "home") and which kind a binding id is
function C.binding(id, by_room)
  id = tonumber(id)
  for k, b in pairs(C.HOME_BINDINGS) do if b == id then return "home", k end end
  for room, bs in pairs(by_room or {}) do for k, b in pairs(bs) do if b == id then return room, k end end end
  return nil
end

--- a keypad button's LED: { on = colour when lit, off = colour when not, state = "1" / "0" }
---   Enable:  lit (enabled colour) while on.
---   Disable: lit (disabled colour) while off.
---   Toggle:  enabled colour while on; disabled colour while off; the whole-home-off colour for a room that is
---            on itself but held off by the whole home.
function C.led(kind, on, why, leds)
  leds = leds or C.LEDS
  if kind == "enable" then return { on = leds.enabled, off = leds.off, state = on and "1" or "0" } end
  if kind == "disable" then return { on = leds.disabled, off = leds.off, state = on and "0" or "1" } end
  return { on = leds.enabled, off = why == "home" and leds.home_off or leds.disabled, state = on and "1" or "0" }
end

return C
