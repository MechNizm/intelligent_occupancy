--[[
  The lights and motion sensors the driver knows about, and their live state.

  Where they come from:
    1. the project itself (C4:GetDevices / GetDevicesByC4iName for the light and motion sensor proxies), and
    2. the Lights and Motion Sensors properties in Composer (multi-select device selectors), which always work, and
    3. door devices chosen on the Setup page: any other device (a door or garage driver such as an Experience
       button) with the variable that says whether it is open. They work as contact sensors from then on.
    4. extract fans chosen on the Setup page (0.6.0): a light driver, a fan relay or a fan Experience button, with
       the variable that says whether it is running (a number over 0, or on / true / closed / active / running).
       A device chosen as a fan is a fan only: it isn't listed as a light (or anything else) too.
       Each fan: { id, var, name, type = light | relay | button, off = the command that turns it off }.
  For each device the level / state variable is found by name (C4:GetDeviceVariables), falling back to the usual
  proxy variable ids, then watched with C4:RegisterVariableListener. Nothing here ever sends a command.

  SDK CHECK: the proxy names and variable ids below are the usual ones for Control4's light_v2 and
  contactsingle motion sensor proxies; confirm them on a controller (Settings > Devices on the Setup page lists
  what was found for each device).
]]
local IO = require("lib.c4io")

local D = {}

D.C4I = {
  light = { "light_v2.c4i", "light.c4i" },
  -- the proxy is called either way, depending on the sensor's driver (NYCE's Zigbee sensor,
  -- MotionSensor_zb_nyce_3043.c4i, uses contactsingle_motionsensor.c4i)
  sensor = { "contactsingle_motionsensor_c4.c4i", "contactsingle_motionsensor.c4i" },
  contact = { "contactsingle_contactswitch_c4.c4i", "contactsingle_contactswitch.c4i" },   -- door reeds and other contact switches
}
-- variable names to look for, and the ids used when the names can't be read
D.VARS = {
  light = { level = { names = { "LIGHT_LEVEL", "Brightness Percent", "LEVEL" }, id = 1001 },
            state = { names = { "LIGHT_STATE", "STATE" }, id = 1000 } },
  -- Control4 motion sensors (contact proxies) report STATE 1 while clear and 0 on motion (seen on a controller,
  -- 0.3.8); Invert on a sensor swaps them for one that reports the other way
  sensor = { state = { names = { "STATE", "MOTION", "SENSOR_STATE" }, id = 1000 } },
  -- SDK CHECK: STATE is 1 while the contact is closed (the door shut), 0 when it opens; Invert swaps them
  contact = { state = { names = { "STATE", "CONTACT_STATE" }, id = 1000 } },
  fan = { state = { names = {}, id = nil } },   -- (always the variable chosen for it)
}
D.FAN_TYPES = { light = true, relay = true, button = true }
-- the usual command that turns each type off (SDK CHECK: light_v2 OFF; the relay proxy's OPEN opens the contact)
D.FAN_OFF = { light = "OFF", relay = "OPEN", button = "OFF" }
D.MAX = 400

function D.new() return { list = {}, by_id = {}, live = {}, key = 0, how = nil } end

local function add(reg, id, kind, name, room, source)
  id = tonumber(id)
  if not id or id <= 0 then return end
  id = math.floor(id)
  local k = id .. ":" .. kind
  local d = reg.by_key[k]
  if d then
    if source == "selected" then d.selected = true end
    if (not d.name or d.name == "") and name then d.name = name end
    if (not d.room_name or d.room_name == "") and room then d.room_name = room end
    return
  end
  if #reg.list >= D.MAX then return end
  d = { id = id, kind = kind, name = name, room_name = room, selected = source == "selected", found = source == "project" }
  reg.list[#reg.list + 1] = d
  reg.by_key[k] = d
end

local function ids_of(prop)
  local out = {}
  for x in tostring(prop or ""):gmatch("[^,%s]+") do if tonumber(x) then out[#out + 1] = tonumber(x) end end
  return out
end

--- Find the devices. selected = { light = "<ids>", sensor = "<ids>" } from the Composer properties.
--- doors = [{ id, var }] and fans = [{ id, var, type, off }] chosen on the Setup page (var: the variable's name,
--- or its id). Keeps the live state of devices that are still there.
function D.discover(st, selected, doors, fans)
  local reg = { list = {}, by_key = {} }
  local how = {}
  for kind, names in pairs(D.C4I) do
    for _, c4i in ipairs(names) do
      local t, via = IO.get_devices(c4i)
      if t then
        if next(t) then how[via] = true end
        for id, v in pairs(t) do
          if type(v) == "table" then add(reg, id, kind, v.deviceName or v.name, v.roomName, "project")
          else add(reg, id, kind, type(v) == "string" and v or nil, nil, "project") end
        end
      end
    end
  end
  for kind, prop in pairs(selected or {}) do
    for _, id in ipairs(ids_of(prop)) do add(reg, id, kind, nil, nil, "selected") end
  end
  for _, x in ipairs(doors or {}) do
    local id = tonumber(x.id)
    if id then
      add(reg, id, "contact", x.name, x.room, "door")
      local d = reg.by_key[math.floor(id) .. ":contact"]
      if d then d.door, d.door_var = true, tostring(x.var or "") end
    end
  end
  local fan_ids = {}
  for _, x in ipairs(fans or {}) do
    local id = tonumber(x.id)
    if id then
      id = math.floor(id)
      add(reg, id, "fan", x.name, x.room, "fan")
      local d = reg.by_key[id .. ":fan"]
      if d then
        d.fan, d.fan_var = true, tostring(x.var or "")
        d.fan_type = D.FAN_TYPES[x.type] and x.type or "button"
        d.off_cmd = (type(x.off) == "string" and x.off ~= "") and x.off or D.FAN_OFF[d.fan_type]
        fan_ids[id] = d
      end
    end
  end
  -- a fan is only a fan (a light driver running one isn't a light as well): it keeps the light's name and room
  if next(fan_ids) then
    local keep = {}
    for _, d in ipairs(reg.list) do
      local f = fan_ids[d.id]
      if f and d.kind ~= "fan" then
        if not f.name or f.name == "" then f.name = d.name end
        if not f.room_name or f.room_name == "" then f.room_name = d.room_name end
        reg.by_key[d.id .. ":" .. d.kind] = nil
      else keep[#keep + 1] = d end
    end
    reg.list = keep
  end
  table.sort(reg.list, function(a, b)
    if a.kind ~= b.kind then return a.kind < b.kind end
    return (a.name or "") < (b.name or "")
  end)
  -- variables to watch
  for _, d in ipairs(reg.list) do
    if not d.name or d.name == "" then d.name = IO.device_name(d.id) or (({ light = "Light ", fan = "Fan " })[d.kind] or "Sensor ") .. d.id end
    local vars = IO.device_vars(d.id)
    d.vars = {}
    for role, spec in pairs(D.VARS[d.kind]) do
      local found
      local chosen = d.door and d.door_var or d.fan and d.fan_var or nil
      if chosen then
        -- the variable chosen for it: by name, else by its id
        if vars then for vid, v in pairs(vars) do
          if type(v) == "table" and (v.name or v.varName) == chosen then found = tonumber(vid) end
        end end
        found = found or tonumber(chosen)
        spec = { names = {}, id = found }
      end
      if vars then
        for vid, v in pairs(vars) do
          local vn = type(v) == "table" and (v.name or v.varName) or nil
          for _, want in ipairs(spec.names) do if vn == want then found = tonumber(vid) end end
          if found then break end
        end
      end
      d.vars[role] = found or spec.id
      d.vars_by_name = d.vars_by_name or (vars ~= nil)
    end
  end
  local old = st.by_id or {}
  st.list, st.by_id = reg.list, {}
  for _, d in ipairs(reg.list) do st.by_id[d.id] = d end
  for id in pairs(st.live) do if not st.by_id[id] then st.live[id] = nil end end
  for id, d in pairs(old) do
    if not st.by_id[id] then for _, vid in pairs(d.vars or {}) do IO.unlisten(id, vid); if st.listening then st.listening[id .. ":" .. vid] = nil end end end
  end
  local h = {}
  for k in pairs(how) do h[#h + 1] = k end
  table.sort(h)
  st.how = #h > 0 and table.concat(h, ", ") or "Composer properties only"
  return st
end

--- What a variable's text means for a device. Returns the live fields it sets.
local function truthy(v)
  v = tostring(v or ""):lower()
  return v == "1" or v == "true" or v == "on" or v == "motion" or v == "closed" or v == "active"
    or v == "close" or v == "shut" or v == "down" or v == "secure" or v == "secured"   -- door and garage drivers' words
end
function D.apply(st, d, role, value, t, invert)
  local l = st.live[d.id] or {}
  st.live[d.id] = l
  local before = tostring(l.level) .. "|" .. tostring(l.motion) .. "|" .. tostring(l.open) .. "|" .. tostring(l.on)
  if d.kind == "light" then
    if role == "level" then
      local n = tonumber(value)
      if n then l.level = math.max(0, math.min(100, math.floor(n + 0.5))); l.has_level = true end
    elseif role == "state" and not l.has_level then   -- the level, once read, says more than on / off
      if not truthy(value) then l.level = 0 elseif (l.level or 0) == 0 then l.level = 100 end
    end
  elseif d.kind == "fan" then
    -- running: a level over 0 (a light driver, a relay's 1), or a word (on, true, closed, active, running)
    local n = tonumber(value)
    local on
    if n then on = n > 0 else on = truthy(value) or tostring(value):lower() == "running" end
    if invert then on = not on end
    l.raw = tostring(value)
    l.on = on
  elseif d.kind == "contact" then
    local closed = truthy(value)
    if invert then closed = not closed end
    l.raw = tostring(value)
    l.open = not closed
  else
    local m = not truthy(value)   -- STATE 0 (open) = motion
    if invert then m = not m end
    l.raw = tostring(value)
    l.motion = m
  end
  if d.kind == "light" then l.level = l.level or 0 end
  -- t: when it last changed (not the first reading at start-up)
  if before ~= tostring(l.level) .. "|" .. tostring(l.motion) .. "|" .. tostring(l.open) .. "|" .. tostring(l.on) then
    if l.seen then l.t = t end
    st.key = st.key + 1
  end
  l.seen = true
end

--- Start watching every known device and read where each one is now.
function D.watch(st, t, inverted)
  st.listening = st.listening or {}
  for _, d in ipairs(st.list) do
    for role, vid in pairs(d.vars or {}) do
      -- read it first: registering sends the current value at once, and that is where it is, not a change
      local v = IO.get_device_var(d.id, vid)
      if v ~= nil then D.apply(st, d, role, v, t, inverted and inverted[d.id]) end
      local k = d.id .. ":" .. vid
      if not st.listening[k] then st.listening[k] = IO.listen(d.id, vid) or nil end
    end
  end
end

--- A watched variable changed. Returns the device when it is one of ours.
function D.changed(st, id, vid, value, t, inverted)
  local d = st.by_id[tonumber(id)]
  if not d then return nil end
  for role, v in pairs(d.vars or {}) do
    if tonumber(v) == tonumber(vid) then D.apply(st, d, role, value, t, inverted and inverted[d.id]); return d end
  end
  return nil
end

--- Read every watched variable again (listeners can miss a change).
function D.reread(st, t, inverted)
  for _, d in ipairs(st.list) do
    for role, vid in pairs(d.vars or {}) do
      local v = IO.get_device_var(d.id, vid)
      if v ~= nil then D.apply(st, d, role, v, t, inverted and inverted[d.id]) end
    end
  end
end

return D
