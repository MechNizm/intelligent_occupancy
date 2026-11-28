--[[
  Mock Control4 runtime for the Intelligent Occupancy tests: properties, variables, events, persist, files,
  timers, and a small project of lights and motion sensors whose variables can be changed (mock.set_var).
  Only implements what lib/c4io.lua calls.
]]
local mock = { clock = 1793613600, timers = {}, vars = {}, events = {}, persist = {}, files = {}, sent_devices = {},
  props_updated = {}, log = {}, devices = {}, listening = {}, dataui = {}, proxy_out = {}, var_reads = 0 }

Properties = {}
PersistData = {}
Variables = mock.vars   -- DriverWorks' table of the driver's own variables (kept across restarts, like a project)
C4 = {}

local timer_id = 0
function C4:SetTimer(ms, fn, rep)
  timer_id = timer_id + 1
  local t = { id = timer_id, due = mock.clock + ms / 1000, ms = ms, fn = fn, rep = rep, active = true }
  function t:Cancel() self.active = false end
  mock.timers[#mock.timers + 1] = t
  return t
end
function C4:UpdateProperty(n, v) Properties[n] = v; mock.props_updated[n] = v end
function C4:SetPropertyAttribs() end
function C4:AddVariable(n, v) mock.vars[n] = v end
function C4:SetVariable(n, v) mock.vars[n] = v end
function C4:DeleteVariable(n) mock.vars[n] = nil end
function C4:FireEvent(n) mock.events[#mock.events + 1] = n end
mock.dyn, mock.dyn_deleted = {}, {}
function C4:AddEvent(id, name) mock.dyn[id] = name end
function C4:DeleteEvent(id) mock.dyn[id] = nil; mock.dyn_deleted[#mock.dyn_deleted + 1] = id end
function mock.count_event(name) local n = 0 for _, e in ipairs(mock.events) do if e == name then n = n + 1 end end return n end
--- jump the clock forward without running every repeating timer in between (timers start again from now)
function mock.jump(seconds)
  mock.clock = mock.clock + seconds
  for _, t in ipairs(mock.timers) do if t.active then t.due = mock.clock + t.ms / 1000 end end
end
function C4:SendToProxy(id, cmd, params, notify) mock.proxy_out[#mock.proxy_out + 1] = { id = id, cmd = cmd, params = params, notify = notify } end
-- dynamic bindings (keypad Button Link connections added by the driver): mock.dyn_bindings[id] = name
mock.dyn_bindings = {}
function C4:AddDynamicBinding(id, kind, provider, name, class) mock.dyn_bindings[id] = name end
function C4:RenameBinding(id, name) mock.dyn_bindings[id] = name end
function C4:RemoveDynamicBinding(id) mock.dyn_bindings[id] = nil end
function C4:UpdatePropertyList(name, items) mock.prop_lists = mock.prop_lists or {}; mock.prop_lists[name] = items end
--- the last thing sent to a binding: mock.last_proxy(binding, cmd)
function mock.last_proxy(id, cmd)
  for i = #mock.proxy_out, 1, -1 do local x = mock.proxy_out[i]; if x.id == id and x.cmd == cmd then return x end end
end
function C4:SendDataToUI(cmd, params) mock.dataui[#mock.dataui + 1] = { cmd = cmd, params = params } end
function C4:PersistGetValue(k) return mock.persist[k] end
function C4:PersistSetValue(k, v) mock.persist[k] = v end
function C4:ErrorLog(s) mock.log[#mock.log + 1] = s end
local handles, hn = {}, 0
function C4:FileExists(n) return mock.files[n] ~= nil end
function C4:FileOpen(n)
  if mock.files_broken then return -1 end
  hn = hn + 1; mock.files[n] = mock.files[n] or ""; handles[hn] = { name = n, pos = 0 }; return hn
end
function C4:FileGetSize(h) return #mock.files[handles[h].name] end
function C4:FileSetPos(h, p) handles[h].pos = p end
function C4:FileWrite(h, len, data)
  local f = handles[h]
  local s = mock.files[f.name]
  mock.files[f.name] = s:sub(1, f.pos) .. data .. s:sub(f.pos + len + 1)
  f.pos = f.pos + len
end
function C4:FileRead(h, len) local f = handles[h]; return mock.files[f.name]:sub(f.pos + 1, f.pos + len) end
function C4:FileClose(h) handles[h] = nil end
function C4:FileDelete(n) mock.files[n] = nil end
function C4:GetDeviceID() return 100 end
function C4:SendToDevice(id, cmd, params) mock.sent_devices[#mock.sent_devices + 1] = { id = id, cmd = cmd, params = params } end
function C4:GetControllerNetworkAddress() return "192.168.1.10" end

-- the project's lights and sensors -----------------------------------------------------------------
-- mock.add_light(id, name, room, level) / mock.add_sensor(id, name, room, state); mock.no_get_devices = true
-- leaves only GetDevicesByC4iName (older OS versions); mock.no_var_names = true hides GetDeviceVariables
function mock.add_light(id, name, room, level)
  mock.devices[id] = { c4i = "light_v2.c4i", name = name, room = room,
    vars = { [1000] = { name = "LIGHT_STATE", value = (level or 0) > 0 and "1" or "0" }, [1001] = { name = "LIGHT_LEVEL", value = tostring(level or 0) } } }
end
function mock.add_sensor(id, name, room, state)   -- STATE "1" clear, "0" motion, as Control4's motion sensors
  mock.devices[id] = { c4i = "contactsingle_motionsensor_c4.c4i", name = name, room = room,
    vars = { [1000] = { name = "STATE", value = state or "1" } } }
end
-- a contact sensor (door reed): STATE 1 while closed, 0 while open
function mock.add_contact(id, name, room, state)
  mock.devices[id] = { c4i = "contactsingle_contactswitch_c4.c4i", name = name, room = room, vars = { [1000] = { name = "STATE", value = state or "1" } } }
end
-- a Control4 room (roomdevice.c4i) with its AV variables, and what is bound to it: mock.add_room(id, name,
-- { video = <TV id>, audio = { ids } }). mock.room_av(id, { video = src, audio = src }) plays a source (0 / nil = off).
mock.bindings = {}
function mock.add_room(id, name, ends)
  mock.devices[id] = { c4i = "roomdevice.c4i", name = name, room = name, vars = {
    [1000] = { name = "CURRENT_SELECTED_DEVICE", value = "0" }, [1001] = { name = "CURRENT_AUDIO_DEVICE", value = "0" },
    [1002] = { name = "CURRENT_VIDEO_DEVICE", value = "0" }, [1010] = { name = "POWER_STATE", value = "0" },
    [1011] = { name = "CURRENT_VOLUME", value = "-1" }, [1031] = { name = "HAS_DISCRETE_VOLUME", value = "1" } } }
  ends = ends or {}
  mock.bindings[id] = { [1] = ends.video }
  for i, a in ipairs(ends.audio or {}) do mock.bindings[id][1 + i] = a end
end
function mock.room_av(id, play, quiet)
  play = play or {}
  local v, a = tonumber(play.video) or 0, tonumber(play.audio) or 0
  local on = v > 0 or a > 0
  mock.set_var(id, 1002, v, quiet); mock.set_var(id, 1001, a, quiet)
  mock.set_var(id, 1000, v > 0 and v or a, quiet); mock.set_var(id, 1010, on and "1" or "0", quiet)
end
function C4:GetBoundProviderDevice(id, binding)
  if mock.no_bindings then error("not on this OS") end
  local b = mock.bindings[tonumber(id)]
  return b and b[tonumber(binding)] or 0
end
function C4:GetDevices(filter)
  if mock.no_get_devices then error("no GetDevices") end
  local out = {}
  for id, d in pairs(mock.devices) do
    if not filter.C4iNames or d.c4i == filter.C4iNames then out[id] = { deviceName = d.name, roomName = d.room, driverFileName = d.c4i } end
  end
  return out
end
-- the Advanced Lighting agent: mock.add_agent(id); mock.run_scene(agent, scene) fires Invoked + Activated the way
-- the agent does; mock.scene_off(agent, scene) fires Deactivated. mock.agent_reply: what SendUIRequest returns.
mock.registered, mock.ui_requests = {}, {}
function mock.add_agent(id) mock.devices[id] = { c4i = "control4_agent_advanced_lighting.c4i", name = "Advanced Lighting", vars = {} } end
function C4:RegisterDeviceEvent(dev, ev) mock.registered[dev .. ":" .. ev] = true end
function C4:UnregisterDeviceEvent(dev, ev) mock.registered[dev .. ":" .. ev] = nil end
function C4:SendUIRequest(dev, cmd, params) mock.ui_requests[#mock.ui_requests + 1] = { dev = dev, cmd = cmd }; return mock.agent_reply and mock.agent_reply[cmd] or "" end
local function fire_dev(agent, ev) if mock.registered[agent .. ":" .. ev] then OnDeviceEvent(agent, ev) end end
function mock.run_scene(agent, id) fire_dev(agent, id * 5 + 4); fire_dev(agent, id * 5) end
function mock.scene_off(agent, id) fire_dev(agent, id * 5 + 1) end
function C4:GetDevicesByC4iName(c4i)
  local out = {}
  for id, d in pairs(mock.devices) do if d.c4i == c4i then out[id] = d.name end end
  return out
end
function C4:GetDeviceDisplayName(id) local d = mock.devices[id]; return d and d.name end
function C4:GetDeviceVariables(id)
  if mock.no_var_names then error("not on this OS") end
  local d = mock.devices[id]
  return d and d.vars or nil
end
function C4:GetDeviceVariable(id, vid)
  mock.var_reads = mock.var_reads + 1
  local d = mock.devices[id]
  return d and d.vars[vid] and d.vars[vid].value or nil
end
-- as on a controller, registering sends the variable's current value straight away
function C4:RegisterVariableListener(id, vid)
  mock.listening[id .. ":" .. vid] = true
  local d = mock.devices[tonumber(id)]
  local v = d and d.vars and d.vars[tonumber(vid)]
  if v and OnWatchedVariableChanged then OnWatchedVariableChanged(id, vid, tostring(v.value)) end
end
function C4:UnregisterVariableListener(id, vid) mock.listening[id .. ":" .. vid] = nil end
--- a device's variable changes; listeners hear about it (unless quiet: a missed change)
function mock.set_var(id, vid, value, quiet)
  local d = mock.devices[id]
  d.vars[vid].value = tostring(value)
  if not quiet and mock.listening[id .. ":" .. vid] then OnWatchedVariableChanged(id, vid, tostring(value)) end
end

local function prune()
  local keep = {}
  for _, t in ipairs(mock.timers) do if t.active then keep[#keep + 1] = t end end
  mock.timers = keep
end
function mock.advance(seconds)
  prune()
  local target = mock.clock + seconds
  while true do
    local nxt
    for _, t in ipairs(mock.timers) do if t.active and (not nxt or t.due < nxt.due) then nxt = t end end
    if not nxt or nxt.due > target then break end
    mock.clock = math.max(mock.clock, nxt.due)
    if nxt.rep then nxt.due = nxt.due + nxt.ms / 1000 else nxt.active = false end
    nxt.fn(nxt)
  end
  mock.clock = target
end

--- A fresh driver: clears the driver's globals and loads driver.lua again (the persist values and files stay,
--- like a controller reboot, unless the test clears them).
function mock.boot()
  for _, k in ipairs({ "S", "OnDriverLateInit", "ExecuteCommand", "UIRequest", "OnWatchedVariableChanged", "OnPropertyChanged", "TestCondition", "OnDriverDestroyed", "OnDeviceEvent" }) do _G[k] = nil end
  mock.registered = {}
  for k in pairs(package.loaded) do if k:match("^lib%.") or k == "driver" then package.loaded[k] = nil end end
  mock.timers = {}
  mock.listening = {}
  require("driver")
  local IO = require("lib.c4io")
  IO.now = function() return mock.clock end
  IO.mode, IO.keep_mode = "Log", true
  OnDriverLateInit()
end

--- One page request the way Composer's tab sends it (REST command, reply read from the slot variable).
--- Bodies over 4000 characters go up in pieces first, as web/shared/bridge.js does.
local J = require("lib.json")
local rid = 0
function mock.api(method, path, body)
  rid = rid + 1
  local text = body == nil and "" or (type(body) == "string" and body or J.encode(body))
  local params = { ID = tostring(rid), METHOD = method, PATH = path, BODY = text, SIZE = "6000", SLOT = "3" }
  if #text > 4000 then
    local up = "u" .. rid
    for off = 0, #text - 1, 4000 do ExecuteCommand("IO_API_UPLOAD", { ID = up, OFFSET = tostring(off), DATA = text:sub(off + 1, off + 4000) }) end
    params.BODY, params.UPLOAD, params.TOTAL = "", up, tostring(#text)
  end
  ExecuteCommand("IO_API", params)
  local out, offset = "", 0
  while true do
    local v = mock.vars["IO_API_REPLY_3"]
    local id, off, total, len = v:match("^([^|]*)|(%d+)|(%d+)|(%d+)|")
    assert(id == tostring(rid), "reply for another request: " .. tostring(v):sub(1, 60))
    local piece = v:sub(#id + #off + #total + #len + 5)
    out = out .. piece
    offset = offset + tonumber(len)
    if offset >= tonumber(total) then break end
    ExecuteCommand("IO_API_PART", { ID = tostring(rid), OFFSET = tostring(offset), SIZE = "6000", SLOT = "3" })
  end
  local r = J.decode(out)
  return r.status, r.data
end

return mock
