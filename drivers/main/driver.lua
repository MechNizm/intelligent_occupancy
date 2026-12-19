--[[
  Intelligent Occupancy - Control4 DriverWorks driver
  Copyright 2026 MechNizm Creative Studios

  Learns how a household moves through the home and lights the way. The floorplan Setup page, the project's
  lights and motion sensors shown live on the plan, Record mode, which logs every motion and light change and
  learns from it, Shadow mode, which scores what it would do (Insights tab), and Auto mode (from 0.4.0), which
  does it: lights the room ahead (each room's Light ahead slider), the room they're in, and turns off rooms it
  got wrong and rooms that empty (lib/auto.lua). Only Auto mode sends commands to lights on its own.

  Pages reach the driver through the controller REST API (Composer tabs: IO_API, replies in IO_API_REPLY_1..8)
  or the Navigator bridge (C4.sendCommand IO_API { DATA }, replies through SendDataToUI IO_API_REPLY).
]]
DRIVER_VERSION = "0.6.20"

local IO = require("lib.c4io")
local J = require("lib.json")
local PL = require("lib.pagelink")
local HTTP = require("lib.http")
local St = require("lib.store")
local FP = require("lib.floorplan")
local DV = require("lib.devices")
local B = require("lib.bands")
local LG = require("lib.evlog")
local TR = require("lib.tracker")
local MD = require("lib.model")
local RC = require("lib.recorder")
local SH = require("lib.shadow")
local SC = require("lib.scenes")
local AV = require("lib.avrooms")
local CT = require("lib.control")
local AU = require("lib.auto")
local SUN = require("lib.sun")
local FB = require("lib.feedback")
local FN = require("lib.fans")

S = S or {}
local floor = math.floor
local function now() return IO.now() end
local function log(lvl, ...) IO.log(lvl, ...) end
local function stamp(t) return os.date("%Y-%m-%d %H:%M", math.floor(tonumber(t) or 0)) end

--------------------------------------------------------------------------------
-- Settings (settings.json + persist "settings"; CLAUDE.md 5)
--------------------------------------------------------------------------------
local DEBUG_LEVELS = { Error = 1, Info = 3, Debug = 4 }
local function default_settings()
  return { debug = "Error", ui = { theme = "" }, setup = { snap = true, idle_pulse = true },
    -- door devices: other drivers (a door or garage Experience button) and the variable that says it's open
    doors = J.array({}),
    -- extract fans (0.6.0): a light driver, fan relay or fan Experience button, the variable that says it's running,
    -- its type (light | relay | button) and the command that turns it off (lib/devices.lua, lib/fans.lua)
    fans = J.array({}),
    -- levels set by hand (0.6.3): { ["<room id>|<light id>"] = { ["<band key>"] = level } }, in place of the level
    -- learned for that light in that room at that time of day (lib/shadow.lua SH.lights); missing = learned
    levels = {},
    -- room times set by hand (0.6.11): { ["<room id>"] = { ["<band key>"] = minutes } }. timers: how long a still
    -- room counts as occupied (in place of the learned time); dwells: the room's dwell time at that time of day (in
    -- place of the dwell set on its Setup panel; 0 = none then). Missing = learned / the Setup panel's.
    timers = {}, dwells = {},
    mode = "Setup",
    -- learning: half-life of the counts (days), how long a still room may stay occupied (minutes), the time bands
    learn = { fade_days = 30, vacancy_min = 2, vacancy_max = 30, bands = J.array(B.DEFAULT) },
    -- what the driver would do (Shadow mode) and, from phase 4, does: how sure it must be of the next room (%),
    -- how many moves it needs to have seen, and the path levels (% ; the daytime bands get no path light)
    -- Auto mode (0.4.0, the spec's defaults from 0.4.1): the daytime path level (none), the Path Timeout (s: a room
    -- lit ahead that nobody reaches goes off again), the ramp (s), the Warning Time before a vacancy off (s), the
    -- Hold Time after a person takes over (min), whether rooms that empty are turned off, whether switches (on / off
    -- only) are used as path lights, and the whole-home pause (0 none, -1 until resumed, else until then).
    -- Each room's own settings are in the floorplan (ahead, automation, vacancy_all, night, after_dark).
    auto = { confidence = 60, min_n = 10, path_evening = 40, path_night = 10, path_day = 0, ahead_s = 45, ramp_s = 2,
      warn_s = 20, hold_min = 30, quiet_s = 10, off_empty = true, path_switches = false, paused_until = 0 },
    -- automatic control on / off: the whole home, each room, keypad LED colours, the schedule (lib/control.lua)
    control = CT.default(),
    started_at = 0 }
end

local function save_settings()
  if S.settings_unreadable then return false end   -- never save defaults over settings we couldn't read
  local t = now()
  local ok = St.save("settings", S.settings, t)
  IO.update_prop("Settings Saved", stamp(t) .. (ok and "" or " (project only: file write failed)"))
  return true
end

-- Composer properties for the Shadow / Auto settings: property, settings.auto key, range
local AUTO_PROPS = { { "Prediction Confidence (%)", "confidence", 10, 95 }, { "Path Level (Evening)", "path_evening", 0, 100 }, { "Path Level (Night)", "path_night", 0, 100 },
  { "Path Level (Day)", "path_day", 0, 100 }, { "Path Timeout (s)", "ahead_s", 15, 900 }, { "Ramp Time (s)", "ramp_s", 0, 10 },
  { "Warning Time (s)", "warn_s", 0, 120 }, { "Hold Time (min)", "hold_min", 1, 240 },   -- (from Path Level (Day): 0.4.x)
  { "Manual Off Delay (s)", "quiet_s", 0, 120 } }   -- (0.4.8)
-- Yes / No properties for the Auto settings
local AUTO_YESNO = { { "Turn Off Empty Rooms", "off_empty" }, { "Path Lights on Switches", "path_switches" } }
local function pairs_props()
  local i = 0
  return function() i = i + 1; local x = AUTO_PROPS[i]; if x then return x[1], x[2], x[3], x[4] end end
end

local function load_settings()
  local s = default_settings()
  local data, info = St.load("settings")
  S.settings_unreadable = nil
  if data then
    St.merge(s, data)
    log(3, "Settings loaded from the %s copy (saved %s)", info.src, stamp(info.saved_at))
    IO.update_prop("Settings Saved", stamp(info.saved_at))
  elseif info.unreadable then
    S.settings_unreadable = true
    log(1, "Saved settings couldn't be read: using defaults for now; the saved copies are kept. Save from the Setup page to replace them.")
    IO.update_prop("Settings Saved", "Couldn't read the saved settings: using defaults (saved copies kept)")
  else
    IO.update_prop("Settings Saved", "Not saved yet")
  end
  -- Composer properties win over saved settings
  local d = IO.prop("Debug Level")
  if d and DEBUG_LEVELS[d] then s.debug = d end
  local fd = tonumber(IO.prop("Learning Fade (days)") or "")
  if fd and fd >= 7 and fd <= 120 then s.learn.fade_days = fd end
  if not B.clean(s.learn.bands) then s.learn.bands = J.array(B.DEFAULT) end
  for prop, key, lo, hi in pairs_props() do
    local v = tonumber(IO.prop(prop) or "")
    if v and v >= lo and v <= hi then s.auto[key] = v end
  end
  for _, x in ipairs(AUTO_YESNO) do
    local v = IO.prop(x[1])
    if v == "Yes" or v == "No" then s.auto[x[2]] = v == "Yes" end
  end
  S.settings = s
end

local function apply_debug()
  IO.level = DEBUG_LEVELS[S.settings.debug] or 1
  if not IO.keep_mode then IO.mode = "Print and Log" end
end

--------------------------------------------------------------------------------
-- Floorplan (floorplan.json + persist "floorplan"; the previous save in floorplan.prev)
--------------------------------------------------------------------------------
local function inverted()
  local m = {}
  for _, d in ipairs(S.fp.devices) do if (d.kind == "sensor" or d.kind == "contact" or d.kind == "fan") and d.invert then m[d.id] = true end end
  return m
end

local function known()
  local k = {}
  for _, d in ipairs(S.dev.list) do k[d.id] = { kind = d.kind, name = d.name } end
  return k
end

local function update_checks()
  S.checks = FP.checks(S.fp, known(), S.dev.live)
  IO.update_prop("Setup Checks", S.checks.summary)
  local n, placed, on = { light = 0, sensor = 0, contact = 0 }, { light = 0, sensor = 0, contact = 0 }, {}
  for _, d in ipairs(S.fp.devices) do on[d.kind .. ":" .. d.id] = true end
  for _, d in ipairs(S.dev.list) do
    n[d.kind] = (n[d.kind] or 0) + 1
    if on[d.kind .. ":" .. d.id] then placed[d.kind] = (placed[d.kind] or 0) + 1 end
  end
  local text = string.format("%d lights (%d placed), %d motion sensors (%d placed)", n.light, placed.light, n.sensor, placed.sensor)
  if n.contact > 0 then text = text .. string.format(", %d contact sensors (%d placed)", n.contact, placed.contact) end
  if (n.fan or 0) > 0 then text = text .. string.format(", %d extract fans (%d placed)", n.fan, placed.fan or 0) end
  IO.update_prop("Devices", text)
end

local function load_floorplan()
  local data, info = St.load("floorplan")
  S.fp_unreadable = nil
  local fp = data and FP.clean(data)
  if fp then
    S.fp, S.fp_saved_at = fp, info.saved_at
    log(3, "Floorplan loaded from the %s copy (saved %s, %d rooms)", info.src, stamp(info.saved_at), #fp.rooms)
    IO.update_prop("Floorplan Saved", stamp(info.saved_at))
  else
    S.fp, S.fp_saved_at = FP.empty(), nil
    if data or info.unreadable then
      S.fp_unreadable = true
      log(1, "The saved floorplan couldn't be read: starting with an empty plan; the saved copies are kept until you save.")
      IO.update_prop("Floorplan Saved", "Couldn't read the saved floorplan (saved copies kept)")
    else
      IO.update_prop("Floorplan Saved", "Not saved yet")
    end
  end
end

local function image_file(floor_id) return "floor_" .. floor_id .. ".img" end

local function save_floorplan(fp)
  local t = now()
  -- keep the plan as it was, for Undo last save
  if S.fp_saved_at and not S.fp_unreadable then St.save("floorplan.prev", S.fp, S.fp_saved_at) end
  fp.rev = (S.fp.rev or 0) + 1
  local file_ok = St.save("floorplan", fp, t)
  -- background pictures of floors that are gone
  local keep = {}
  for _, f in ipairs(fp.floors) do keep[f.id] = true end
  for _, f in ipairs(S.fp.floors) do if not keep[f.id] then IO.file_write(image_file(f.id), "") end end
  S.fp, S.fp_saved_at, S.fp_unreadable = fp, t, nil
  IO.update_prop("Floorplan Saved", stamp(t) .. (file_ok and "" or " (project only: file write failed)"))
  update_checks()
  if S.plan_changed then S.plan_changed() end
  return file_ok
end

--------------------------------------------------------------------------------
-- Devices
--------------------------------------------------------------------------------
local function selected()
  return { light = IO.prop("Lights") or "", sensor = IO.prop("Motion Sensors") or "", contact = IO.prop("Contact Sensors") or "" }
end

function S.discover()
  DV.discover(S.dev, selected(), S.settings.doors, S.settings.fans)
  DV.watch(S.dev, now(), inverted())
  log(3, "Found %d lights and motion sensors (%s)", #S.dev.list, S.dev.how)
  update_checks()
end

function OnWatchedVariableChanged(idDevice, idVariable, strValue)
  if S.av_heard and S.av_heard(idDevice, idVariable, strValue) then return end
  if not S.dev then return end
  local before = S.dev.live[tonumber(idDevice)]
  local was_level, was_motion, was_open, was_on = before and before.level, before and before.motion, before and before.open, before and before.on
  local d = DV.changed(S.dev, idDevice, idVariable, strValue, now(), inverted())
  if d and S.heard then
    local l = S.dev.live[d.id] or {}
    -- the first reading of a device (at start-up, or when it's first watched) is where it is, not a change
    if d.kind == "light" and l.level ~= was_level and was_level ~= nil then S.heard(d, "light", l.level, was_level)
    elseif d.kind == "sensor" and l.motion ~= was_motion and was_motion ~= nil then S.heard(d, "sensor", l.motion)
    elseif d.kind == "contact" and l.open ~= was_open and was_open ~= nil then S.heard(d, "contact", l.open)
    elseif d.kind == "fan" and l.on ~= was_on and was_on ~= nil then log(3, "%s %s", d.name, l.on and "running" or "off") end
  end
  if d then log(4, "%s (%d) variable %s = %s", d.name, d.id, tostring(idVariable), tostring(strValue)) end
  -- a sensor that reports for the first time can clear a setup check
  if d and d.kind == "sensor" and S.checks and not S.checks.ready then
    local was = S.checks.summary
    update_checks()
    if was ~= S.checks.summary then log(3, "Setup checks: %s", S.checks.summary) end
  end
end

--------------------------------------------------------------------------------
-- Room audio and video (lib/avrooms.lua): each plan room linked to a Control4 room shows a TV and / or speaker
-- that lights up while the room's AV is on. Read only: nothing is sent to a room.
--------------------------------------------------------------------------------
S.av = S.av or { rooms = {}, links = {}, watching = {}, raw = {}, live = {} }

-- every plan room's icons, from its linked room's variables; the page's live key moves on when one changes
local function av_update()
  local av, on = S.av, {}
  local changed = false
  for _, pr in ipairs(S.fp.rooms) do
    local link = av.links[pr.id]
    local x = J.null
    if link then
      local st = AV.read(av.raw[link.id])
      local ic = AV.icons(st, link.kind)
      x = { c4 = link.id, kind = link.kind or J.null, on = st.on == true, known = st.on ~= nil, tv = ic.tv, speaker = ic.speaker }
      if x.on then on[#on + 1] = pr.name end
    end
    local was = av.live[pr.id]
    local sig = function(v) return v == J.null and "-" or string.format("%s|%s|%s|%s|%s", v.c4, tostring(v.kind), tostring(v.on), tostring(v.tv), tostring(v.speaker)) end
    if not was or sig(was) ~= sig(x) then
      changed = true
      if was and was ~= J.null and x ~= J.null and was.on ~= x.on then log(3, "%s: audio and video %s", pr.name, x.on and "on" or "off") end
    end
    av.live[pr.id] = x
  end
  for id in pairs(av.live) do
    local keep = false
    for _, pr in ipairs(S.fp.rooms) do if pr.id == id then keep = true end end
    if not keep then av.live[id] = nil; changed = true end
  end
  if changed and S.dev then S.dev.key = S.dev.key + 1 end
  local text = table.concat(on, ", ")
  if text ~= av.on_text then av.on_text = text; IO.set_var("AV_ON_ROOMS", text) end
end

-- which Control4 room each plan room shows, and watch just those rooms' variables
local function av_relink()
  local av, want = S.av, {}
  av.links = {}
  for _, pr in ipairs(S.fp.rooms) do
    local r, how = AV.link(pr, av.rooms)
    if r then av.links[pr.id] = { id = r.id, name = r.name, kind = r.kind, how = how }; want[r.id] = true end
  end
  for id, ids in pairs(av.watching) do
    if not want[id] then
      for _, vid in pairs(ids) do IO.unlisten(id, vid) end
      av.watching[id], av.raw[id] = nil, nil
    end
  end
  for id in pairs(want) do
    if not av.watching[id] then
      -- the variables by name, else by their usual ids
      local vars, ids = IO.device_vars(id), {}
      for role, spec in pairs(AV.VARS) do
        ids[role] = spec[2]
        for vid, v in pairs(vars or {}) do
          if type(v) == "table" and (v.name or v.varName) == spec[1] and tonumber(vid) then ids[role] = tonumber(vid) end
        end
      end
      av.watching[id], av.raw[id] = ids, {}
      for role, vid in pairs(ids) do av.raw[id][role] = IO.get_device_var(id, vid) end
      for _, vid in pairs(ids) do IO.listen(id, vid) end
    end
  end
  av_update()
end

--- the project's Control4 rooms (and what each has, from its bindings), then the links
function S.av_discover()
  local t = IO.get_devices(AV.C4I)
  local rooms = {}
  for id, v in pairs(t or {}) do
    id = tonumber(id)
    if id and #rooms < 300 then
      local name = type(v) == "table" and (v.deviceName or v.name) or (type(v) == "string" and v) or nil
      local r = { id = math.floor(id), name = name or IO.device_name(id) or ("Room " .. id) }
      if IO.bindings_supported() then
        -- (when the controller won't say, the kind stays unknown and both icons are drawn)
        local failed = false
        local kind = AV.kind(function(b) local v, err = IO.bound_provider(id, b); if err then failed = true end; return v end)
        if not failed then r.kind = kind end
      end
      rooms[#rooms + 1] = r
    end
  end
  table.sort(rooms, function(a, b) return a.name:lower() < b.name:lower() end)
  S.av.rooms, S.av.listed = rooms, t ~= nil
  av_relink()
  log(3, "Found %d Control4 rooms for audio and video", #rooms)
end

--- a room variable changed: true when it was one of ours
function S.av_heard(id, vid, value)
  id = tonumber(id)
  local ids = id and S.av.watching[id]
  if not ids then return false end
  for role, v in pairs(ids) do
    if v == tonumber(vid) then
      S.av.raw[id][role] = value
      av_update()
      log(4, "Room %d variable %s = %s", id, tostring(vid), tostring(value))
      return true
    end
  end
  return false
end

--- read every watched room variable again (listeners can miss a change)
function S.av_reread()
  for id, ids in pairs(S.av.watching) do
    for role, vid in pairs(ids) do local v = IO.get_device_var(id, vid); if v ~= nil then S.av.raw[id][role] = v end end
  end
  av_update()
end
S.av_relink = av_relink

local function av_rooms_list()
  local out = J.array({})
  for _, r in ipairs(S.av.rooms) do out[#out + 1] = { id = r.id, name = r.name, kind = r.kind or J.null } end
  return out
end

--------------------------------------------------------------------------------
-- Learning (Record mode): recorder -> event log -> tracker -> model (spec "Record mode", "Learning model")
--------------------------------------------------------------------------------
local MODES = { Setup = true, Record = true, Shadow = true, Auto = true }   -- the same list as build/driverxml.js
local LEARNING = { Record = true, Shadow = true, Auto = true }               -- the modes that record and learn
local EVENTS = { "Mode Changed", "Automation Paused", "Automation Resumed", "Home Occupied", "Home Vacant", "Learning Ready",
  "Override Detected", "New Device Found", "Device Ready",
  "Control Enabled", "Control Disabled", "Room Control Enabled", "Room Control Disabled" }   -- (0.3.18)   -- the same list, in the same order, as build/driverxml.js
local ROOM_EVENT_BASE = 1000
S.L = S.L or {}
local L = S.L

local function recording() return S.settings and LEARNING[S.settings.mode] == true end
-- (Auto mode works out what to do as Shadow does, and goes on scoring it)
local function shadowing() return S.settings and (S.settings.mode == "Shadow" or S.settings.mode == "Auto") end
-- (while the learned model can't be read, Auto runs as Record: it learns, and touches no lights)
local function autoing() return S.settings and S.settings.mode == "Auto" and not L.model_unreadable end
local function band_of(t) return B.key(t, S.settings.learn.bands) end
local function fire(name) log(3, "Event: %s", name); IO.fire(name) end

local function save_model()
  if not L.model or L.model_unreadable then return false end
  local t = now()
  local ok = St.save("model", L.model, t)
  L.model_dirty = false
  L.model_saved = t
  IO.update_prop("Model Saved", stamp(t) .. (ok and "" or " (project only: file write failed)"))
  return ok
end

-- Feedback on Auto mode (lib/feedback.lua): saved as the settings are (persist + feedback.json). New actions are
-- saved at most once a minute; a person's score straight away. A copy that can't be read is never saved over
-- until a person scores something.
local function save_feedback()
  if not S.fb or S.fb_unreadable then return false end
  local t = now()
  FB.prune(S.fb, t)
  local ok = St.save("feedback", S.fb, t)
  S.fb_dirty, S.fb_saved = false, t
  local sm = FB.summary(S.fb, t, 7)
  IO.update_prop("Feedback", string.format("%d actions in 7 days, %d scored%s; saved %s%s", sm.actions, sm.scored,
    sm.right and string.format(" (%d%% right)", math.floor(sm.right * 100 + 0.5)) or "", stamp(t), ok and "" or " (project only: file write failed)"))
  return ok
end
S.save_feedback = save_feedback
local function load_feedback()
  local data, info = St.load("feedback")
  S.fb = FB.clean(data)
  S.fb_unreadable = nil
  if S.fb then
    S.fb_saved = info.saved_at
    IO.update_prop("Feedback", string.format("%d actions kept; saved %s", #S.fb.items, stamp(info.saved_at)))
  else
    S.fb = FB.new()
    if data or info.unreadable then
      S.fb_unreadable = true
      log(1, "The feedback on Auto mode couldn't be read: starting a new list, without saving over the old copies until something is scored")
      IO.update_prop("Feedback", "Couldn't read the saved feedback (copies kept until something is scored)")
    else
      IO.update_prop("Feedback", "Nothing yet: actions are listed once the driver is in Auto mode")
    end
  end
end

local function load_model()
  local data, info = St.load("model")
  L.model_unreadable = nil
  if type(data) == "table" and data.v == 1 and type(data.bands) == "table" then
    L.model, L.model_saved = data, info.saved_at
    data.devices = data.devices or {}
    IO.update_prop("Model Saved", stamp(info.saved_at))
  else
    L.model = MD.new(now())
    if data or info.unreadable then
      L.model_unreadable = true
      log(1, "The learned model couldn't be read: learning into a new one, without saving over the old copies. Relearn from history, or Forget all learning, to replace it.")
      IO.update_prop("Model Saved", "Couldn't read the learned model (saved copies kept)")
    else
      IO.update_prop("Model Saved", "Nothing learned yet")
    end
  end
end

local function room_name(id) for _, r in ipairs(S.fp.rooms) do if r.id == id then return r.name end end return tostring(id) end
local function device_name(id)
  if SC.is_key(id) then
    local a, n = SC.parse_key(id)
    for _, x in ipairs(S.fp.scenes or {}) do if x.agent == a and x.id == n then return x.name end end
    return "Scene " .. tostring(n)
  end
  local d = S.dev and S.dev.by_id[tonumber(id)]
  return d and d.name or ("Device " .. tostring(id))
end

-- variables for programming
local VARS = { { "MODE", "STRING" }, { "HOME_OCCUPIED", "BOOL" }, { "OCCUPIED_ROOMS", "STRING" }, { "LAST_ROOM", "STRING" },
  { "LEARNING_PROGRESS", "NUMBER" }, { "NEW_DEVICES", "NUMBER" }, { "PREDICTED_ROOM", "STRING" }, { "PREDICTION_SCORE", "NUMBER" },
  { "AV_ON_ROOMS", "STRING" }, { "CONTROL_ENABLED", "BOOL" }, { "CONTROL_OFF_ROOMS", "STRING" }, { "LAST_CONTROL_ROOM", "STRING" },
  { "AUTOMATION_PAUSED", "BOOL" }, { "HELD_ROOMS", "STRING" } }   -- (the last two: 0.4.1)
local function room_var(id) return room_name(id) .. " Occupied" end

-- each room has its own Occupied and Vacant events and Occupied variable, kept by room id so renaming and
-- reordering rooms keeps them (events are only deleted for rooms that are really gone: C4:DeleteEvent deletes
-- their programming too)
local function sync_rooms()
  -- while the saved floorplan can't be read, the plan in use is empty: removing "gone" rooms would delete every
  -- room's events, and C4:DeleteEvent deletes their programming too. Leave them all until the plan is saved.
  if S.fp_unreadable then return end
  local known = J.decode(IO.persist_get("room_events") or "") or {}
  local next_id = tonumber(known._next) or ROOM_EVENT_BASE
  local want = {}
  for _, r in ipairs(S.fp.rooms) do want[r.id] = r end
  for id, e in pairs(known) do
    if id ~= "_next" and not want[id] then
      IO.del_event(e.occ); IO.del_event(e.vac)
      if e.var then IO.del_var(e.var) end
      known[id] = nil
    end
  end
  for _, r in ipairs(S.fp.rooms) do
    local e = known[r.id]
    if not e then e = { occ = next_id, vac = next_id + 1 }; next_id = next_id + 2; known[r.id] = e end
    if e.name ~= r.name then
      -- SDK CHECK: C4:AddEvent with an id that exists already gives that event the new name
      IO.add_event(e.occ, r.name .. " Occupied", "When someone comes into " .. r.name)
      IO.add_event(e.vac, r.name .. " Vacant", "When " .. r.name .. " has been empty for its vacancy time")
      if e.var and e.var ~= room_var(r.id) then IO.del_var(e.var) end
      e.name = r.name
    end
    e.var = room_var(r.id)
    IO.add_var(e.var, L.tracker and L.tracker.occupied[r.id] and "1" or "0", "BOOL")
  end
  known._next = next_id
  IO.persist_set("room_events", J.encode(known))
  L.room_events = known
end

local function publish_occupancy()
  if not L.tracker then return end
  local occ = TR.occupied_rooms(L.tracker)
  local names = {}
  for _, r in ipairs(occ) do names[#names + 1] = room_name(r) end
  IO.set_var("OCCUPIED_ROOMS", table.concat(names, ", "))
  IO.set_var("HOME_OCCUPIED", #occ > 0)
  if L.tracker.cur then IO.set_var("LAST_ROOM", room_name(L.tracker.cur)) end
end

-- a motion sensor's learned hold time: { s = seconds or null, n = motions it's from, need = motions needed }
local function held_info(id)
  local h, n = MD.hold(L.model, id)
  return { s = h or J.null, n = math.floor((n or 0) + 0.5), need = MD.HOLD_SAMPLES }
end

-- a room time set by hand on the Insights Rooms page (minutes), for a time of day, or nil (0.6.11)
local function room_time_set(kind, room, band)
  local o = S.settings[kind] and S.settings[kind][tostring(room)]
  local v = type(o) == "table" and tonumber(o[band]) or nil
  return (v and v >= 0 and v <= 240) and math.floor(v + 0.5) or nil
end
-- how long a still room counts as occupied at a time of day (s): set by hand, else learned (m: the model)
local function timer_in(m, room, band)
  local v = room_time_set("timers", room, band)
  if v and v > 0 then return v * 60, "set" end
  local ls = S.settings.learn
  local s, learned = MD.timer(m, room, band, ls.vacancy_min * 60, ls.vacancy_max * 60, 300)
  return s, learned and "learned" or "default"
end
-- a room's dwell time (s): it stays occupied at least this long. Set for that time of day on the Insights Rooms
-- page, else on its Setup panel
local function dwell_of(room, band)
  local v = band and room_time_set("dwells", room, band)
  if v then return v * 60 end
  for _, r in ipairs(S.fp and S.fp.rooms or {}) do if r.id == room then return (tonumber(r.dwell) or 0) * 60 end end
  return 0
end
-- the extract fans on the plan, and whether each is running: { { id, room, on } }
local function plan_fans()
  local out = {}
  for _, d in ipairs(S.fp and S.fp.devices or {}) do
    if d.kind == "fan" then out[#out + 1] = { id = d.id, room = d.room ~= J.null and d.room or nil, on = (S.dev.live[d.id] or {}).on == true } end
  end
  return out
end
-- a room's fan dwell (s): while a fan in it runs, it stays occupied at least this long (lib/fans.lua)
local function fan_dwell_of(room)
  for _, r in ipairs(S.fp and S.fp.rooms or {}) do if r.id == room then return FN.dwell(r, plan_fans()) end end
  return 0
end
local function vacancy_timer(room, t)
  local band = band_of(t)
  local v = math.max(dwell_of(room, band), fan_dwell_of(room), (timer_in(L.model, room, band)))
  -- Auto mode: someone came back during the warning before its lights went off: the room waits longer, once more
  -- for each time, until its lights go off without anyone coming back (lib/auto.lua)
  local b = L.auto and L.auto.boost[room]
  if b then v = v * (1 + b) end
  return v
end

-- Shadow mode: what the driver would do (lib/shadow.lua), scored into the model's shadow stats
-- (any other band, the daytime ones and any added on the Insights page, uses Path Level (Day))
local PATH_BAND = { night = "path_night", late = "path_night", early = "path_night", evening = "path_evening" }
-- each room's Light ahead slider (room.ahead, 0-100; null = the home's Prediction Confidence) as the chance it needs
local function plan_room_of(room) for _, r in ipairs(S.fp and S.fp.rooms or {}) do if r.id == room then return r end end end
local function ahead_of(room)
  for _, r in ipairs(S.fp and S.fp.rooms or {}) do if r.id == room then return r.ahead end end
  return nil
end
-- the level set by hand for a light in a room at a time of day (Insights, Rooms), or nil: the learned level
local function level_set(room, light, band)
  light = tonumber(light) and math.floor(tonumber(light)) or light
  local o = S.settings.levels and S.settings.levels[tostring(room) .. "|" .. tostring(light)]
  local v = type(o) == "table" and tonumber(o[band]) or nil
  return (v and v >= 0 and v <= 100) and math.floor(v + 0.5) or nil   -- (0: kept off there then, 0.6.5)
end
-- the lights still on the plan with a level set by hand in a room at a time of day: { { light, level } }, sorted
-- (0.6.13: a level set links the light there, so these are turned on even before anything is learned)
local function on_plan(l)
  if SC.is_key(l) then
    local a, n = SC.parse_key(l)
    for _, x in ipairs(S.fp and S.fp.scenes or {}) do if x.agent == a and x.id == n then return true end end
    return false
  end
  for _, d in ipairs(S.fp and S.fp.devices or {}) do if d.kind == "light" and d.id == l then return true end end
  return false
end
local function levels_set_in(room, band)
  local out, pre = {}, tostring(room) .. "|"
  for k in pairs(type(S.settings.levels) == "table" and S.settings.levels or {}) do
    if k:sub(1, #pre) == pre then
      local part = k:sub(#pre + 1)
      local l = tonumber(part) or part
      local v = level_set(room, l, band)
      if v and on_plan(l) then out[#out + 1] = { light = l, level = v } end
    end
  end
  table.sort(out, function(a, b) return tostring(a.light) < tostring(b.light) end)
  return out
end
local function shadow_ctx()
  local a = S.settings.auto
  local conf = (a.confidence or 60) / 100
  return { band = band_of, conf = conf, min_n = a.min_n or 10, levels = L.tracker and L.tracker.levels or {},
    skip = L.tracker and L.tracker.programmed or {}, over = level_set, sets = levels_set_in,
    ahead = L.tracker and L.tracker.auto_lit or {},
    thr = function(room) return SH.threshold(ahead_of(room), conf) end,
    skip_path = function(l) return S.skip_path and S.skip_path(l) or false end,
    occupied = function(room) return L.tracker and L.tracker.occupied[room] == true end,
    held = function(room) return S.control_held and S.control_held(room) or false end,
    path_level = function(t) local id = band_of(t):match(":(.+)$"); local k = PATH_BAND[id] or "path_day"; return a[k] or 0 end }
end
local function stats() L.model.shadow = L.model.shadow or { days = {} }; return L.model.shadow end

-- Auto mode: switching a light (lights: RAMP_TO_LEVEL, or ON / OFF for one marked as a switch; scenes: activate /
-- deactivate), marked as this driver's so the change isn't learned as a person's
local function light_type(id)
  for _, d in ipairs(S.fp.devices) do if d.kind == "light" and d.id == id then return d.light_type end end
end
local function is_switch(l) return not SC.is_key(l) and light_type(l) == "switch" end
function S.skip_path(l) return is_switch(l) and not S.settings.auto.path_switches end
-- at most one command per light every RATE_S seconds, so a flickering sensor can't flicker the lights: a command
-- sooner waits, and only the last one waiting is sent
local RATE_S = 2
L.sent_at, L.waiting = L.sent_at or {}, L.waiting or {}
local send_now
function S.auto_send(light, level, set)
  local t = now()
  -- (a level set by hand: the tracker keeps it out of the learned levels, lib/model.lua M.leave)
  if L.tracker then L.tracker.hand = L.tracker.hand or {}; L.tracker.hand[light] = (set and level > 0) or nil end
  local last = L.sent_at[light]
  if last and t - last < RATE_S then
    local first = L.waiting[light] == nil
    L.waiting[light] = level
    if first then
      IO.timer(math.max(1, RATE_S - (t - last)) * 1000, function()
        local lv = L.waiting[light]
        L.waiting[light] = nil
        if lv and autoing() then send_now(light, lv) end
      end, false)
    end
    return true
  end
  return send_now(light, level)
end
send_now = function(light, level)
  L.sent_at[light] = now()
  L.sent_lv = L.sent_lv or {}; L.sent_lv[light] = level   -- (an off just after its own dim is a person's: Manual Off Delay)
  if SC.is_key(light) then
    local agent, id = SC.parse_key(light)
    return S.run_scene(agent, id, level > 0 and "activate" or "deactivate")
  end
  if L.rec then RC.sent(L.rec, light, now()) end
  if light_type(light) == "switch" then IO.send_to_device(light, level > 0 and "ON" or "OFF", {})
  else
    -- SDK CHECK: the light proxy's RAMP_TO_LEVEL { LEVEL, TIME (ms) }
    IO.send_to_device(light, "RAMP_TO_LEVEL", { LEVEL = math.floor(level + 0.5), TIME = math.floor((S.settings.auto.ramp_s or 2) * 1000) })
  end
  log(3, "Auto: %s %s", device_name(light), level > 0 and ("to " .. math.floor(level + 0.5) .. "%") or "off")
  return true
end
local function live_level(l)
  if SC.is_key(l) then return (S.scene_live[l] or {}).on and 100 or 0 end
  local x = S.dev.live[l]
  return x and x.level or 0
end
-- dark: between sunset and sunrise from the Latitude and Longitude properties; without them, the evening, late,
-- night and early bands
local DARK_BANDS = { evening = true, late = true, night = true, early = true }
local function location()
  local lat, lon = tonumber(IO.prop("Latitude") or ""), tonumber(IO.prop("Longitude") or "")
  if lat and lon and lat >= -90 and lat <= 90 and lon >= -180 and lon <= 180 then return lat, lon end
end
function S.dark(t)
  local lat, lon = location()
  if lat then return SUN.dark(t, lat, lon) end
  return DARK_BANDS[band_of(t):match(":(.+)$") or ""] == true
end
-- seconds since motion in a room (0 while a sensor there shows it; nil: none seen)
local function motion_age(room, t)
  local tr = L.tracker
  if not tr then return nil end
  if TR.sees(tr, room) then return 0 end
  local last = math.max(tr.last[room] or 0, tr.cleared[room] or 0)
  return last > 0 and t - last or nil
end
local function room_policy(room) return AU.room_policy(plan_room_of(room)) end
local function n1(x) return string.format("%g", math.floor(x * 10 + 0.5) / 10) end
-- why someone came into a room and no light was turned on (lib/auto.lua A.enter), for the log. "unlinked": what
-- was learned there at this time of day so far, light by light
local function why_text(room, reason, t)
  if reason ~= "unlinked" then return reason end
  local any = false
  for l, rs in pairs(L.tracker and L.tracker.rooms_of or {}) do
    if not L.tracker.programmed[l] then for _, r in ipairs(rs) do if r == room then any = true end end end
  end
  if not any then return "it has no lights on the floorplan that this driver may switch (programmed lights are left alone)" end
  local band = B.label(band_of(t), S.settings.learn.bands)
  local zero = {}
  for _, x in ipairs(MD.links(L.model, band_of(t), room)) do
    if x.linked and level_set(room, x.light, band_of(t)) == 0 then zero[#zero + 1] = device_name(x.light) end
  end
  if #zero > 0 then return string.format("its linked light%s set to 0%% for %s (Insights, Rooms): %s", #zero > 1 and "s are" or " is", band, table.concat(zero, ", ")) end
  local parts = {}
  for _, x in ipairs(MD.links(L.model, band_of(t), room)) do
    if x.n > 0 then
      local prog = L.tracker and L.tracker.programmed[x.light] and ", programmed: never switched by this driver" or ""
      parts[#parts + 1] = string.format("%s on in %d%% of %s visits%s", device_name(x.light), math.floor(x.p * 100 + 0.5), n1(x.n), prog)
    end
  end
  return string.format("no light is linked to it for %s yet (%s; a light is linked once it was turned on in %d%% of %d or more visits, or once its level is set on the Insights Rooms page)",
    band, #parts > 0 and table.concat(parts, "; ") or "no light has been turned on there at this time of day yet",
    math.floor(MD.LINK * 100 + 0.5), MD.LIGHT_SAMPLES)
end
-- why lights stayed on in an empty room (lib/auto.lua env.why_on), for the log and the lists
local function why_on_text(room, reason, lights)
  local names = {}
  if reason ~= "lights" then
    for _, l in ipairs(lights or {}) do names[#names + 1] = device_name(l) end
    return table.concat(names, ", ") .. " left on: " .. reason
  end
  for _, x in ipairs(lights or {}) do
    local why
    if x.why == "shared" then
      local busy = {}
      for _, r in ipairs(L.tracker and L.tracker.rooms_of[x.light] or {}) do
        if r ~= room and L.tracker.occupied[r] then busy[#busy + 1] = room_name(r) end
      end
      why = "it also lights " .. (#busy > 0 and table.concat(busy, ", ") or "another room") .. ", where someone is"
    elseif x.why == "night" then why = "a person turned it on, in a night mode room (its lights a person turned on aren't turned off)"
    else why = "it wasn't turned on by this driver (only lights it turned on go off, unless the room's Vacancy applies to all lights is ticked)" end
    names[#names + 1] = device_name(x.light) .. " left on: " .. why
  end
  return table.concat(names, "; ")
end
local function auto_env()
  local a = S.settings.auto
  return { send = S.auto_send, level = live_level, off_empty = a.off_empty ~= false,
    path_s = a.ahead_s or 45, hold_s = (a.hold_min or 30) * 60, warn_s = a.warn_s or 20, quiet_s = a.quiet_s or 10,
    room_lights = function(room) local v = L.tracker and L.tracker.visit[room]; return v and v.lights or {} end,
    occupied = function(room) return L.tracker and L.tracker.occupied[room] == true end,
    rooms_of = function(l) return L.tracker and L.tracker.rooms_of[l] or {} end,
    room = room_policy, paused = function() return S.paused() end,
    night_band = function(t) local id = band_of(t):match(":(.+)$"); return id == "night" or id == "late" end,
    dark = S.dark, motion_age = motion_age, skip_path = S.skip_path, is_switch = is_switch,
    override = function(room) log(3, "Auto: %s taken over by hand: on hold", room_name(room)); fire("Override Detected") end,
    why_on = function(room, reason, t, lights)
      local text = why_on_text(room, reason, lights)
      log(3, "Auto: %s empty, %s", room_name(room), text)
      if L.shadow then
        local ids = {}
        for _, x in ipairs(lights or {}) do ids[#ids + 1] = type(x) == "table" and x.light or x end
        SH.note(L.shadow, { t = t, kind = "stayed_on", room = room, why = text, lights = ids })
      end
    end,
    why = function(room, reason, t)
      local text = why_text(room, reason, t)
      log(3, "Auto: %s entered, no light turned on: %s", room_name(room), text)
      -- the Shadow report's recent list too, as "stayed dark" (not when its lights were on already; not Feedback)
      if L.shadow and reason ~= AU.ALREADY_ON then
        SH.note(L.shadow, { t = t, kind = "dark", room = room, why = text })
        local v = L.tracker and L.tracker.visit[room]
        if v then L.dark_noted = L.dark_noted or {}; L.dark_noted[room] = v.t0 end   -- (once a visit: S.dark_check)
      end
    end,
    count = function(field, t) SH.count(stats(), t, field) end,
    note = function(item)
      if L.shadow then SH.note(L.shadow, item) end
      S.feedback_note(item)
    end }
end
--- Auto mode did something: kept for the Feedback page, with the levels it set and the time band
function S.feedback_note(item)
  if not S.fb or not autoing() then return end
  local levels = {}
  local st = L.auto or {}
  for _, l in ipairs(item.lights or {}) do
    local x = st.lit and st.lit[l]
    local w = st.warn and item.room and st.warn[item.room]
    if item.kind == "warn" and w and w.levels[l] then levels[l] = w.levels[l]
    elseif x and (item.kind == "ahead" or item.kind == "auto_on") then levels[l] = math.floor(x.level + 0.5) end
  end
  if not FB.add(S.fb, item, { levels = levels, band = B.label(band_of(item.t or now()), S.settings.learn.bands) }, now()) then return end
  S.fb_dirty = true
  if S.push_views then S.push_views(false) end
end

-- the whole-home pause (settings.auto.paused_until: 0 running, -1 until resumed, else until then). Learning goes on.
function S.paused()
  local u = S.settings and S.settings.auto.paused_until or 0
  return u == -1 or (u > 0 and now() < u)
end
local function publish_pause()
  local u = S.settings.auto.paused_until or 0
  local on = S.paused()
  IO.set_var("AUTOMATION_PAUSED", on)
  IO.update_prop("Automation", on and (u == -1 and "Paused until resumed" or ("Paused until " .. stamp(u))) or "Running")
end
--- minutes: nil or 0 until resumed
function S.pause(minutes, why)
  local m = tonumber(minutes)
  local was = S.paused()
  S.settings.auto.paused_until = (m and m > 0) and math.floor(now() + m * 60) or -1
  if L.auto then L.auto.ahead = {}; L.auto.warn = {} end   -- nothing more happens to rooms lit ahead or warned
  S.settings_unreadable = nil; save_settings()
  publish_pause()
  if not was then fire("Automation Paused") end
  log(3, "Automation paused (%s)%s", why or "?", (m and m > 0) and string.format(" for %d min", m) or "")
end
function S.resume(why)
  local was = (S.settings.auto.paused_until or 0) ~= 0   -- (a timed pause that has just run out counts)
  S.settings.auto.paused_until = 0
  S.settings_unreadable = nil; save_settings()
  publish_pause()
  if was then fire("Automation Resumed"); log(3, "Automation resumed (%s)", why or "?") end
end
local function publish_prediction()
  local p = L.shadow and L.shadow.pending
  IO.set_var("PREDICTED_ROOM", p and room_name(p.rooms[1].room) or "")
end

-- what the tracker reports, learned with weight w (1 live; less for old events when relearning)
local function sink_for(m, w_of, live)
  local sh = function() return live and shadowing() and L.shadow end
  return {
    move = function(prev, from, to, t)
      MD.move(m, band_of(t), prev, from, to, w_of(t))
      if sh() then
        local ctx = shadow_ctx()
        SH.move(L.shadow, stats(), m, ctx, prev, from, to, t)
        if L.auto and autoing() then
          local env = auto_env()
          -- turned dark by hand and walked out: that visit is over; motion there in the Manual Off Delay is them leaving
          if AU.move(L.auto, env, m, ctx, to, L.shadow.pending, t, from) and L.tracker then
            TR.vacate(L.tracker, from, t, math.max(L.auto.off_at[from] + env.quiet_s, t + TR.EXIT_SETTLE))
            log(4, "Auto: %s turned off by hand and left: the next motion there is a new visit", room_name(from))
          end
        end
        publish_prediction()
      end
    end,
    still = function(room, gap, t) MD.still(m, band_of(t), room, gap, w_of(t)) end,
    leave = function(room, visit, t)
      if sh() then
        local ctx = shadow_ctx()
        SH.leave(L.shadow, stats(), ctx, room, visit, t)
        if L.auto and autoing() then AU.leave(L.auto, auto_env(), ctx, room, visit, t) end
        publish_prediction()
      end
      -- (a light set to 0% there then wasn't offered: not a visit that didn't want it, unless someone turned it on)
      visit.held = nil
      for _, l in ipairs(visit.lights or {}) do
        if level_set(room, l, band_of(visit.t0)) == 0 then visit.held = visit.held or {}; visit.held[l] = true end
      end
      -- (0.6.17) occupied only through a sensor that also covers another room, with nobody switching a light there:
      -- maybe nobody was in here, so nothing is learned from it
      if visit.shared and not next(visit.on or {}) then return end
      MD.leave(m, band_of(visit.t0), room, visit, w_of(t))
    end,
    off = function(room, light, gap, t)
      if sh() then SH.off(L.shadow, stats(), room, light, gap, vacancy_timer(room, t), t) end
      MD.off(m, band_of(t), room, light, gap, w_of(t))
    end,
    sensor = function(sensor, room, agree, t)
      if MD.sensor(m, sensor, agree, t) and live then fire("Device Ready"); log(3, "%s is ready", device_name(sensor)) end
    end,
    hold = function(sensor, sec, t)
      local before = live and MD.hold(m, sensor)
      MD.hold_add(m, sensor, sec, t)
      local after = live and MD.hold(m, sensor)
      if live and after and after ~= before then log(4, "%s: hold time %d s (learned)", device_name(sensor), after) end
    end,
    occupied = live and function(room, on, t)
      if on and sh() then
        local ctx = shadow_ctx()
        SH.enter(L.shadow, stats(), m, ctx, room, t)
        if L.auto and autoing() then AU.enter(L.auto, auto_env(), m, ctx, room, t) end
      end
      local e = L.room_events and L.room_events[room]
      if e then
        IO.set_var(e.var, on)
        IO.fire(room_name(room) .. (on and " Occupied" or " Vacant"))
      end
      local any = #TR.occupied_rooms(L.tracker) > 0
      if any ~= L.home_occupied then L.home_occupied = any; fire(any and "Home Occupied" or "Home Vacant") end
      publish_occupancy()
    end or nil,
  }
end

local function levels_now()
  local out = {}
  for id, l in pairs(S.dev.live) do if l.level then out[id] = l.level end end
  for k, l in pairs(S.scene_live) do out[k] = l.on and 100 or 0 end
  return out
end

-- a new tracker for the current floorplan (the model is kept)
local function build_tracker()
  L.tracker = TR.new(S.fp, sink_for(L.model, function() return 1 end, true), vacancy_timer, levels_now(),
    function(sensor) return (MD.hold(L.model, sensor)) end, function(room, t) return dwell_of(room, band_of(t)) end)
  for _, d in ipairs(S.fp.devices) do if d.kind ~= "fan" then MD.device(L.model, d.id, d.kind, now()) end end
end

local function new_devices()
  local placed = {}
  for _, d in ipairs(S.fp.devices) do placed[d.kind .. ":" .. d.id] = true end
  local n = 0
  for _, d in ipairs(S.dev.list) do if not placed[d.kind .. ":" .. d.id] then n = n + 1 end end
  for _, d in pairs(L.model and L.model.devices or {}) do if d.state ~= "ready" then n = n + 1 end end
  return n
end

local function publish_learning(force)
  local t = now()
  if not force and L.published_at and t - L.published_at < 60 then return end   -- at most once a minute (CLAUDE.md 6)
  L.published_at = t
  local pr = MD.progress(L.model)
  L.progress = pr
  local pct = math.floor(pr.home * 100 + 0.5)
  IO.set_var("LEARNING_PROGRESS", pct)
  IO.set_var("NEW_DEVICES", new_devices())
  IO.update_prop("Learning Progress", recording() and string.format("%d%% (%d visits)", pct, math.floor(pr.visits + 0.5)) or (pr.visits > 0 and string.format("%d%%, paused in Setup", pct) or "Not started"))
  IO.update_prop("Events Logged Today", tostring(L.log and L.log.today == LG.file_for(t) and L.log.today_n or 0))
  if pr.ready and not L.model.ready_fired then L.model.ready_fired = true; L.model_dirty = true; fire("Learning Ready") end
  local sc = SH.score(stats(), t, 7).totals
  local score = sc.score and math.floor(sc.score * 100 + 0.5) or nil
  IO.set_var("PREDICTION_SCORE", score or 0)
  IO.update_prop("Prediction Score", score and string.format("%d%% of %d moves (last 7 days)", score, sc.pred)
    or (shadowing() and "No predictions yet" or "Shadow mode not run yet"))
end

-- Auto mode: motion in a room that already counts as occupied isn't a new visit, so A.enter makes no decision and
-- nothing is switched. When all its lights are off, say why once a visit (the log, and "stayed dark" in the Shadow
-- report's recent list), with what would stop them coming on now
function S.dark_check(sensor, t)
  local tr = L.tracker
  if not (L.auto and autoing() and tr and L.shadow) then return end
  local room = tr.chosen[sensor]
  local v = room and tr.visit[room]
  if not v or not tr.occupied[room] or v.t0 >= t then return end   -- (a new visit: A.enter decided)
  L.dark_noted = L.dark_noted or {}
  if L.dark_noted[room] == v.t0 then return end
  for _, l in ipairs(v.lights or {}) do if (live_level(l) or 0) > 0 then return end end
  L.dark_noted[room] = v.t0
  local env, ctx = auto_env(), shadow_ctx()
  local reason = AU.blocked(L.auto, env, ctx, room, t)
  if not reason and #SH.lights(L.model, band_of(t), room, ctx.skip, ctx.over, ctx.sets) == 0 then reason = "unlinked" end
  local text = string.format("it has counted as occupied since %s, so this motion isn't a new visit and nothing is switched on; %s",
    os.date("%H:%M", math.floor(v.t0)), reason and ("and " .. why_text(room, reason, t)) or "its lights are linked, and would come on at a new visit")
  log(3, "Auto: motion in %s, no light turned on: %s", room_name(room), text)
  SH.note(L.shadow, { t = t, kind = "dark", room = room, why = text })
end

-- Auto mode: extract fans left running in empty rooms go off after their run-on time (lib/fans.lua)
function S.fan_tick(t)
  L.fans = L.fans or FN.new()
  FN.tick(L.fans, {
    fans = plan_fans,
    room = plan_room_of,
    occupied = function(room) return L.tracker and L.tracker.occupied[room] == true end,
    may_off = function(room)
      if not autoing() or S.paused() or S.control_held(room) then return false end
      local a = room_policy(room).automation
      return a == "full" or a == "off_only"
    end,
    off = function(f, mins)
      local d = S.dev.by_id[f.id]
      local cmd = d and d.off_cmd or "OFF"
      IO.send_to_device(f.id, cmd, {})
      log(3, "Auto: %s %s, %s empty %d min (fan run-on)", device_name(f.id), cmd, room_name(f.room), mins)
      if L.shadow then SH.note(L.shadow, { t = t, kind = "fan_off", room = f.room, lights = { f.id }, after = mins }) end
    end }, t)
end

-- a light or sensor changed (OnWatchedVariableChanged)
function S.heard(d, kind, value, prev)
  if not recording() then return end
  local t = now()
  if kind == "sensor" or kind == "contact" then
    if value then RC.motion(L.rec, t) end   -- a door opening means someone is about, as motion does
    local ev = kind == "sensor" and { t = t, s = d.id, m = value and 1 or 0 } or { t = t, c = d.id, o = value and 1 or 0 }
    LG.add(L.log, ev); TR.event(L.tracker, ev)
    if kind == "sensor" and value then S.dark_check(d.id, t) end
    L.model_dirty = true
  else
    RC.light(L.rec, t, d.id, value, prev)
    -- off, and not by this driver: the Manual Off Delay starts now, before the change is tagged
    if L.auto and autoing() and (tonumber(value) or 0) == 0 and not (L.rec.sent[d.id] and t - L.rec.sent[d.id] <= RC.DRIVER_S and (L.sent_lv and L.sent_lv[d.id] or 0) == 0) then AU.light_off(L.auto, auto_env(), d.id, t) end
    if not L.tag_timer then L.tag_timer = IO.timer(2000, function() L.tag_timer = nil; S.tag_lights() end, false) end
  end
end

-- (0.6.20) rooms turned dark by hand while occupied, in rooms set to end the visit then (AU.touched): the visit
-- ends now; motion in the Manual Off Delay (at least TR.EXIT_SETTLE) is them on the way out, and after that it's a
-- new visit that lights the room again
local function end_dark(rooms, t)
  if not (L.tracker and rooms and #rooms > 0) then return end
  local q = math.max(S.settings.auto.quiet_s or 10, TR.EXIT_SETTLE)
  for _, room in ipairs(rooms) do
    if L.tracker.occupied[room] then
      TR.vacate(L.tracker, room, t, t + q)
      log(3, "Auto: %s turned dark by hand: it counts as empty now, and the next motion there (after %d s) turns its lights on again", room_name(room), q)
    end
  end
end

function S.tag_lights(all)
  local rooms_of = L.tracker and function(l) return L.tracker.rooms_of[l] end or nil
  local programmed = L.tracker and function(l) return L.tracker.programmed[l] == true end or nil
  for _, ev in ipairs(RC.ready(L.rec, now(), all, rooms_of, programmed)) do
    local ends
    if L.auto and ev.w ~= "driver" then ends = AU.touched(L.auto, autoing() and auto_env() or nil, ev.l, tonumber(ev.v) or 0, ev.w, ev.t) end   -- someone else set it: it's theirs now
    LG.add(L.log, ev); TR.event(L.tracker, ev)
    end_dark(ends, ev.t)
    L.model_dirty = true
  end
  if #L.rec.pending > 0 and not L.tag_timer then L.tag_timer = IO.timer(2000, function() L.tag_timer = nil; S.tag_lights() end, false) end
end

-- every 15 s: empty rooms; every minute: write the log, the properties; every 10 min: save the model; nightly: fade
local function learn_tick()
  if not recording() then return end
  local t = now()
  TR.tick(L.tracker, t)
  if L.shadow and L.shadow.pending then SH.expire(L.shadow, t); if not L.shadow.pending then publish_prediction() end end
  if L.auto and autoing() then
    AU.tick(L.auto, auto_env(), shadow_ctx(), t)
    local names = {}
    for r in pairs(L.auto.hold) do names[#names + 1] = room_name(r) end
    table.sort(names)
    local v = table.concat(names, ", ")
    if v ~= L.held_var then L.held_var = v; IO.set_var("HELD_ROOMS", v) end
  end
  if autoing() then S.fan_tick(t) end
  -- a timed pause runs out
  local pu = S.settings.auto.paused_until or 0
  if pu > 0 and t >= pu then S.resume("its time ran out") end
  L.ticks = (L.ticks or 0) + 1
  if L.ticks % 4 == 0 then
    LG.flush(L.log)
    for _, id in ipairs(MD.lights_ready(L.model, t)) do fire("Device Ready"); log(3, "%s is ready", device_name(id)) end
    publish_learning()
    local day = os.date("%Y-%m-%d", t)
    if L.day and L.day ~= day then
      MD.fade(L.model, t, S.settings.learn.fade_days)
      LG.prune(t)
      L.model_dirty = true
    end
    L.day = day
  end
  if L.model_dirty and (not L.model_saved or t - L.model_saved >= 600) then save_model() end
  if S.fb_dirty and (not S.fb_saved or t - S.fb_saved >= 60) then save_feedback() end
end

function S.publish_status()
  local mode = S.settings.mode
  IO.update_prop("Status", mode == "Record" and "Recording: learning how lights and rooms are used. No lights are switched by the driver."
    or mode == "Shadow" and "Shadow: learning, and scoring what it would do against what people do. No lights are switched by the driver."
    or mode == "Auto" and (L.model_unreadable and "Auto, but the learned model couldn't be read: recording only, no lights switched. Relearn from history, or Forget all learning, to start again."
      or "Auto: lighting the way ahead and the rooms people are in, and turning off empty rooms. Still learning.")
    or "Setup: draw the home and place lights and sensors on the Setup tab")
end

local function set_mode(mode, why)
  if not MODES[mode] then return false, "Unknown mode " .. tostring(mode) end
  local old = S.settings.mode
  if old == mode then return true end
  if LEARNING[mode] and not LEARNING[old] and S.checks and not S.checks.ready and why ~= "force" and why ~= "boot" then
    return false, "Fix the setup checks first: " .. ((S.checks.blocks[1] or {}).text or S.checks.summary)
  end
  if LEARNING[old] and not LEARNING[mode] then S.tag_lights(true); LG.flush(L.log); save_model() end
  S.settings.mode = mode
  if LEARNING[mode] and not LEARNING[old] then
    if (S.settings.started_at or 0) == 0 then S.settings.started_at = now() end
    build_tracker()
    L.day = os.date("%Y-%m-%d", now())
  end
  -- Shadow starts with nothing pending; leaving it clears the prediction
  L.shadow = (mode == "Shadow" or mode == "Auto") and SH.new() or nil
  -- Auto starts with nothing lit by it; leaving it leaves the lights as they are
  L.auto = mode == "Auto" and AU.new() or nil
  publish_prediction()
  if why ~= "boot" then save_settings() end
  IO.update_prop("Mode", mode)
  IO.set_var("MODE", mode)
  IO.update_prop("Recording Since", (S.settings.started_at or 0) > 0 and stamp(S.settings.started_at) or "Not started")
  S.publish_status()
  if why ~= "boot" then fire("Mode Changed") end   -- not on every restart
  log(3, "Mode %s -> %s", old, mode)
  publish_learning(true)
  return true
end

-- sensors' hold times are about the hardware, not the household: keep the ones learned from more motions than the
-- new model has (a log shorter than the learning, or Forget all learning)
local function keep_holds(from, to)
  for k, d in pairs(from and from.devices or {}) do
    if d.held then
      local _, n_old = MD.hold(from, k)
      local _, n_new = MD.hold(to, k)
      if n_old > n_new then
        local x = MD.device(to, k, d.kind, d.since)
        x.held = {}
        for b, v in pairs(d.held) do x.held[b] = v end
      end
    end
  end
end

-- Rebuild the model from the event log, a day's file per step so the controller stays responsive
function S.relearn(done)
  if L.relearn then return false end
  S.tag_lights(true); LG.flush(L.log)
  local files = LG.files()
  local t_now, half = now(), S.settings.learn.fade_days
  local m = MD.new(t_now)
  local tr
  local w_of = function(t) return 0.5 ^ (math.max(0, t_now - t) / 86400 / half) end
  tr = TR.new(S.fp, sink_for(m, w_of, false), function(room, t)
    local band = band_of(t)
    return math.max(dwell_of(room, band), (timer_in(m, room, band)))
  end, {}, function(sensor)   -- the hold times learned so far (from before the log too), else what this pass learns
    return (L.model and MD.hold(L.model, sensor)) or (MD.hold(m, sensor))
  end, function(room, t) return dwell_of(room, band_of(t)) end)
  L.relearn = { i = 0, n = #files, events = 0 }
  local function step()
    local r = L.relearn
    r.i = r.i + 1
    if r.i <= r.n then
      for _, ev in ipairs(LG.read(files[r.i])) do TR.event(tr, ev); r.events = r.events + 1 end
      IO.timer(50, step, false)
      return
    end
    TR.tick(tr, t_now + 86400)   -- close the visits still open
    m.faded_at = t_now
    m.ready_fired = L.model and L.model.ready_fired or false
    m.shadow = L.model and L.model.shadow or nil   -- the Shadow scores aren't in the log: keep them
    for _, d in ipairs(S.fp.devices) do if d.kind ~= "fan" then MD.device(m, d.id, d.kind, (L.model and L.model.devices[tostring(d.id)] or {}).since or t_now) end end
    keep_holds(L.model, m)
    MD.lights_ready(m, t_now)
    L.model, L.model_unreadable, L.relearn = m, nil, nil
    save_model()
    S.publish_status()
    if recording() then build_tracker() end
    publish_learning(true)
    log(3, "Relearned from %d day(s) of history, %d events", r.n, r.events)
    if done then done(r) end
  end
  step()
  return true
end

function S.forget(room)
  if room then MD.forget_room(L.model, room)
  else
    local old = L.model
    L.model = MD.new(now())
    L.model_unreadable = nil
    for _, d in ipairs(S.fp.devices) do if d.kind ~= "fan" then MD.device(L.model, d.id, d.kind, now()) end end
    if old then keep_holds(old, L.model) end
    S.publish_status()
  end
  save_model()
  publish_learning(true)
end

--------------------------------------------------------------------------------
-- Advanced Lighting scenes (lib/scenes.lua): heard through the agent's events, run with its commands
--------------------------------------------------------------------------------
S.scene_live = S.scene_live or {}      -- [key] = { on, t }
S.scene_events = S.scene_events or {}  -- [agent .. ":" .. event id] = true: registered
local function plan_scene(agent, id)
  for _, x in ipairs(S.fp.scenes or {}) do if x.agent == agent and x.id == id then return x end end
  return nil
end
-- listen to the events of the scenes on the plan (and, while listening for new ones, of every scene id)
local function sync_scene_events()
  local want = {}
  for _, x in ipairs(S.fp.scenes or {}) do for _, ev in pairs(SC.events(x.id)) do want[x.agent .. ":" .. ev] = { x.agent, ev } end end
  if S.scene_listen and now() < S.scene_listen.until_t then
    for _, ag in ipairs(S.scene_listen.agents) do
      for id = 0, SC.LISTEN_IDS - 1 do for _, ev in pairs(SC.events(id)) do want[ag .. ":" .. ev] = { ag, ev } end end
    end
  end
  for k in pairs(S.scene_events) do
    if not want[k] then local a, e = k:match("^(%d+):(%d+)$"); IO.unlisten_event(a, e); S.scene_events[k] = nil end
  end
  for k, x in pairs(want) do if not S.scene_events[k] then S.scene_events[k] = IO.listen_event(x[1], x[2]) or false end end
end
S.sync_scene_events = sync_scene_events

function S.find_agents()
  S.agents = SC.find_agents(IO.all_devices())
  return S.agents
end

-- ask each agent for its scenes (SDK CHECK: not documented; what comes back is kept for the page)
function S.discover_scenes()
  local agents, found, tried = S.find_agents(), J.array({}), J.array({})
  for _, ag in ipairs(agents) do
    for _, req in ipairs(SC.REQUESTS) do
      local r = IO.ui_request(ag.id, req, {})
      tried[#tried + 1] = { agent = ag.id, request = req, reply = r and r:sub(1, 400) or J.null }
      for _, x in ipairs(r and SC.parse_list(r) or {}) do found[#found + 1] = { agent = ag.id, id = x.id, name = x.name } end
      if #found > 0 then break end
    end
  end
  S.scene_tried = tried
  return { agents = agents, found = found, tried = tried }
end

-- run a scene: activate | deactivate | toggle. Marked as this driver's, so its light changes aren't a person's.
function S.run_scene(agent, id, action)
  local cmd = ({ activate = "ACTIVATE_SCENE", deactivate = "DEACTIVATE_SCENE", toggle = "TOGGLE_SCENE" })[action or "activate"]
  if not cmd then return false, "Unknown action" end
  local key = SC.key(agent, id)
  if L.rec then RC.sent(L.rec, key, now()) end
  IO.send_to_device(agent, cmd, { SCENE_ID = tonumber(id) })
  log(3, "Scene %s (%s): %s", device_name(key), key, cmd)
  return true
end

-- an event from another device: the Advanced Lighting agent's scene events
function OnDeviceEvent(firingDeviceId, eventId)
  local agent = tonumber(firingDeviceId)
  local id, kind = SC.event_of(eventId)
  if not agent or not id or not kind then return end
  local t, key = now(), SC.key(agent, id)
  if S.scene_listen and t < S.scene_listen.until_t then
    local h = S.scene_listen.heard
    local found = false
    for _, x in ipairs(h) do if x.agent == agent and x.id == id then x.t = t; x.kind = kind; found = true end end
    if not found and #h < 100 then h[#h + 1] = { agent = agent, id = id, kind = kind, t = t } end
  end
  local x = plan_scene(agent, id)
  if not x then return end
  local l = S.scene_live[key] or {}
  local was = l.on
  l.on = kind ~= "deactivated"
  -- "invoked" and "activated" both come for one run: count a run once
  local again = kind ~= "deactivated" and l.ran and t - l.ran < 2
  if kind ~= "deactivated" then l.ran = t end
  l.t = t
  S.scene_live[key] = l
  if S.dev then S.dev.key = S.dev.key + 1 end
  log(4, "Scene %s: %s", x.name, kind)
  if not recording() or again or (kind == "deactivated" and was == false) then return end
  RC.scene(L.rec, t)
  local sent = L.rec.sent[key]
  local who = (sent and t - sent <= RC.DRIVER_S and t >= sent) and "driver" or RC.scene_who(L.rec, t)
  local ev = { t = t, sc = key, a = l.on and 1 or 0, w = who }
  if L.auto and who ~= "driver" and not l.on and autoing() then AU.light_off(L.auto, auto_env(), key, t) end   -- (Manual Off Delay)
  local ends
  if L.auto and who ~= "driver" then ends = AU.touched(L.auto, autoing() and auto_env() or nil, key, l.on and 100 or 0, who, t) end
  LG.add(L.log, ev); TR.event(L.tracker, ev)
  end_dark(ends, t)
  L.model_dirty = true
end

-- the floorplan was saved: the tracker follows the new plan, the rooms' events and variables follow its rooms
function S.plan_changed()
  sync_scene_events()
  av_relink()
  if S.control_plan_changed then S.control_plan_changed() end
  if S.sweep_room_vars then S.sweep_room_vars() end
  if not L.model then return end
  sync_rooms()
  if recording() then
    local lit = L.tracker and L.tracker.auto_lit
    build_tracker()
    if lit then for l, v in pairs(lit) do L.tracker.auto_lit[l] = v end end   -- (what Auto lit stays its own)
  end
  publish_learning(true)
end

-- new devices in the project (not on the plan, not seen before): New Device Found
local function check_new_devices()
  local raw = IO.persist_get("seen_devices")
  local seen = J.decode(raw or "") or {}
  local first = raw == nil or raw == ""
  local placed, n = {}, 0
  for _, d in ipairs(S.fp.devices) do placed[d.kind .. ":" .. d.id] = true end
  for _, d in ipairs(S.dev.list) do
    local k = d.kind .. ":" .. d.id
    if not seen[k] then
      seen[k] = true
      if not first and not placed[k] then n = n + 1; log(3, "New %s found: %s", d.kind == "light" and "light" or "motion sensor", d.name) end
    end
  end
  IO.persist_set("seen_devices", J.encode(seen))
  if n > 0 then fire("New Device Found") end
end
S.check_new_devices = check_new_devices

-- the Shadow report: the last 7 days' scores, each day, each room, and the latest decisions
local function shadow_info()
  local st, t = stats(), now()
  local sc = SH.score(st, t, 7)
  local days = J.array({})
  for i = 6, 0, -1 do
    local k = os.date("%Y-%m-%d", t - i * 86400)
    local d = st.days and st.days[k] or {}
    days[#days + 1] = { date = k, moves = d.moves or 0, pred = d.pred or 0, right = d.right or 0, on_hit = d.on_hit or 0, on_false = d.on_false or 0,
      on_miss = d.on_miss or 0, vac = d.vac or 0, early = d.early or 0, saved = d.saved or 0 }
  end
  local rooms = J.array({})
  for _, x in ipairs(sc.rooms) do rooms[#rooms + 1] = { id = x.room, name = room_name(x.room), pred = x.pred, right = x.right, share = x.share,
    unused = x.unused, per = x.per, main = x.main == true, low = x.low == true, wasteful = x.wasteful == true } end
  -- what if: each level's totals, and its main rooms
  local whatif = J.array({})
  for _, w in ipairs(sc.whatif) do
    local main = J.array({})
    for _, x in ipairs(w.rooms) do
      if x.main then main[#main + 1] = { id = x.room, name = room_name(x.room), pred = x.pred, share = x.share, per = x.per, low = x.low == true, wasteful = x.wasteful == true } end
    end
    whatif[#whatif + 1] = { level = w.level, pred = w.pred, right = w.right, unused = w.unused, score = w.score or J.null,
      coverage = w.coverage or J.null, per = w.per or J.null, ready = w.ready == true, main = main }
  end
  local recent = J.array({})
  local list = L.shadow and L.shadow.recent or {}
  for i = #list, 1, -1 do
    local e = list[i]
    local lights = J.array({})
    for _, x in ipairs(e.lights or e.path or {}) do
      local id = type(x) == "table" and x.light or x
      lights[#lights + 1] = { name = device_name(id), level = type(x) == "table" and x.level or J.null }
    end
    recent[#recent + 1] = { t = e.t, kind = e.kind, room = e.room and room_name(e.room) or J.null, from = e.from and room_name(e.from) or J.null,
      to = e.to and room_name(e.to) or J.null, said = e.said and room_name(e.said) or J.null, p = e.p or J.null, after = e.after or J.null, lights = lights,
      why = e.why or J.null, ctl_off = e.ctl_off == true }
  end
  local p = L.shadow and L.shadow.pending
  return { active = shadowing(), totals = sc.totals, rooms = rooms, ready = sc.ready, days = days, recent = recent, whatif = whatif,
    gate = { right = SH.GATE_RIGHT, unused = SH.GATE_UNUSED, pred = SH.GATE_PRED }, confidence = S.settings.auto.confidence,
    pending = p and { from = room_name(p.from), to = room_name(p.rooms[1].room), p = p.rooms[1].p } or J.null }
end

-- Auto mode now: paused, rooms on hold, rooms in their warning
local function auto_now()
  local held, warn = J.array({}), J.array({})
  local t = now()
  if L.auto then
    for r in pairs(L.auto.hold) do if AU.held(L.auto, r, t) then local h = L.auto.hold[r]; held[#held + 1] = { room = r, name = room_name(r), why = h.why, until_t = h.until_t or J.null } end end
    for r, w in pairs(L.auto.warn) do warn[#warn + 1] = { room = r, name = room_name(r), t = w.t } end
  end
  return { active = autoing() == true, unreadable = S.settings.mode == "Auto" and L.model_unreadable == true, paused = S.paused(),
    paused_until = S.settings.auto.paused_until or 0, held = held, warn = warn, located = location() ~= nil }
end

-- what the Insights page shows
local function insights()
  local m, edges = L.model, S.settings.learn.bands
  local pr = MD.progress(m)
  local rooms = J.array({})
  for _, r in ipairs(S.fp.rooms) do
    local p = pr.rooms[r.id] or { visits = 0, share = 0 }
    local timers, links = {}, J.array({})
    for _, key in ipairs(B.all(edges)) do
      local v, learned = MD.timer(m, r.id, key, S.settings.learn.vacancy_min * 60, S.settings.learn.vacancy_max * 60, 300)
      local ts, ds = room_time_set("timers", r.id, key), room_time_set("dwells", r.id, key)
      timers[key] = { s = v, learned = learned, set = (ts and ts > 0) and ts or J.null, dwell_set = ds or J.null, dwell = math.floor(dwell_of(r.id, key) / 60 + 0.5) }
      local shown = {}
      for _, x in ipairs(MD.links(m, key, r.id)) do
        if x.n >= 1 and not (L.tracker and L.tracker.programmed[x.light]) then
          local set = level_set(r.id, x.light, key)
          shown[x.light] = true
          links[#links + 1] = { band = key, light = x.light, name = device_name(x.light), p = x.p, n = x.n, level = x.level or J.null,
            linked = x.linked or (set ~= nil and set > 0), learned = x.linked, set = set or J.null }
        end
      end
      -- (0.6.13) lights with a level set there and nothing learned there yet: linked by the level set
      for _, x in ipairs(levels_set_in(r.id, key)) do
        if not shown[x.light] and not (L.tracker and L.tracker.programmed[x.light]) then
          shown[x.light] = true
          links[#links + 1] = { band = key, light = x.light, name = device_name(x.light), p = 0, n = 0, level = J.null, linked = x.level > 0, learned = false, set = x.level }
        end
      end
      -- (0.6.15) every other light and scene placed in the room, nothing learned or set yet, so a level can be set by hand
      local rest = {}
      for id, rs in pairs(L.tracker and L.tracker.rooms_of or {}) do
        if not shown[id] and not L.tracker.programmed[id] then
          for _, x in ipairs(rs) do if x == r.id then rest[#rest + 1] = id; break end end
        end
      end
      table.sort(rest, function(a, b) return tostring(device_name(a)):lower() < tostring(device_name(b)):lower() end)
      for _, id in ipairs(rest) do
        links[#links + 1] = { band = key, light = id, name = device_name(id), p = 0, n = 0, level = J.null, linked = false, learned = false, set = J.null }
      end
      local b = m.bands[key]
      local rv = b and b.rooms[r.id]
      if rv then timers[key].visits = rv.visits end
    end
    local tv = L.tracker and L.tracker.visit[r.id]
    rooms[#rooms + 1] = { id = r.id, name = r.name, floor = r.floor, visits = p.visits, share = p.share, timers = timers, links = links,
      occupied = L.tracker and L.tracker.occupied[r.id] == true, dwell = r.dwell or J.null,
      until_exit = (L.tracker and L.tracker.until_exit[r.id]) and r.exit_max or J.null,
      waiting = (L.tracker and L.tracker.until_exit[r.id] and L.tracker.occupied[r.id] and tv and not tv.exited) and true or false }
  end
  local routes = J.array({})
  for _, key in ipairs(B.all(edges)) do
    local b = m.bands[key]
    for from, to in pairs(b and b.moves or {}) do
      if not from:find(">", 1, true) then
        local total = 0
        for _, v in pairs(to) do total = total + v end
        for r, v in pairs(to) do routes[#routes + 1] = { band = key, from = from, to = r, n = v, p = v / total, total = total } end
      end
      -- the two-room routes ("Bedroom then Hall leads to Bathroom")
      local a, f = from:match("^(.-)>(.+)$")
      if a then
        local total = 0
        for _, v in pairs(to) do total = total + v end
        for r, v in pairs(to) do if total >= MD.SAMPLES then routes[#routes + 1] = { band = key, prev = a, from = f, to = r, n = v, p = v / total, total = total } end end
      end
    end
  end
  table.sort(routes, function(a, c) return a.n > c.n end)
  while #routes > 80 do table.remove(routes) end
  local devices = J.array({})
  for _, d in ipairs(S.fp.devices) do
    local x = m.devices[tostring(d.id)] or {}
    if d.kind ~= "fan" then devices[#devices + 1] = { id = d.id, kind = d.kind, name = device_name(d.id), state = x.state or "learning", since = x.since or J.null,
      starts = x.starts or 0, checks = x.checks or 0, agree = x.agree or 0, ready_at = x.ready_at or J.null,
      held = d.kind == "sensor" and held_info(d.id) or J.null, hold = d.kind == "sensor" and d.hold or J.null } end
  end
  local recent = J.array({})
  for i = #L.log.recent, 1, -1 do
    local ev = L.log.recent[i]
    local what = ev.s and (ev.m == 1 and "motion" or "clear") or ev.c and (ev.o == 1 and "open" or "closed")
      or ev.sc and (ev.a == 1 and "scene on" or "scene off") or "light"
    local id = ev.s or ev.l or ev.c or ev.sc
    recent[#recent + 1] = { t = ev.t, what = what, device = id, name = device_name(id), level = ev.v or J.null, prev = ev.p or J.null,
      who = ev.w or J.null, together = ev.g == 1 }
  end
  -- Auto mode's "stayed dark" and "stayed on" decisions, with their reasons, among the events (shown here only:
  -- they aren't in the event log files, so relearning doesn't see them)
  local oldest = #L.log.recent > 0 and L.log.recent[1].t or 0
  local added = false
  for _, e in ipairs(L.shadow and L.shadow.recent or {}) do
    if (e.kind == "dark" or e.kind == "stayed_on") and e.t >= oldest then
      recent[#recent + 1] = { t = e.t, what = e.kind == "dark" and "stayed dark" or "stayed on", name = room_name(e.room), why = e.why or J.null, who = "driver" }
      added = true
    end
  end
  if added then table.sort(recent, function(a, c) return a.t > c.t end) end
  local bands = J.array({})
  for _, key in ipairs(B.all(edges)) do
    -- (and its hours: from its start to the next band's, the last one to midnight)
    local id, from, to = key:match(":(.+)$"), nil, 24
    for i, e in ipairs(edges or B.DEFAULT) do if e.id == id then from = e.from; to = (edges or B.DEFAULT)[i + 1] and (edges or B.DEFAULT)[i + 1].from or 24 end end
    bands[#bands + 1] = { key = key, label = B.label(key, edges), from = from or J.null, to = to }
  end
  return { mode = S.settings.mode, started_at = S.settings.started_at or 0, progress = { home = pr.home, visits = pr.visits, ready = pr.ready },
    rooms = rooms, routes = routes, devices = devices, recent = recent, bands = bands, settings = S.settings.learn,
    now = { occupied = L.tracker and J.array(TR.occupied_rooms(L.tracker)) or J.array({}), room = L.tracker and L.tracker.cur or J.null },
    log = { files = #LG.files(), bytes = LG.size(), today = L.log.today == LG.file_for(now()) and L.log.today_n or 0 },
    model = { saved = L.model_saved or J.null, unreadable = L.model_unreadable == true, events = m.n, faded_at = m.faded_at },
    relearn = L.relearn and { i = L.relearn.i, n = L.relearn.n } or J.null, checks_ready = S.checks and S.checks.ready,
    shadow = shadow_info(), auto = S.settings.auto, auto_now = auto_now() }
end

--------------------------------------------------------------------------------
-- Automatic control on / off (lib/control.lua): the whole home and each room, from keypads (Button Link
-- connections), programming, the Setup tab, the companion Navigator driver and the schedule
--------------------------------------------------------------------------------
local function ctl() return S.settings.control end
S.ctl_views = S.ctl_views or {}     -- companion buttons registered: { [device id] = { room, icon } }
local VIEW_FIELDS = { "room", "theme", "kind", "floor", "lights", "roomoff", "control", "unlocked" }   -- (kept in persist "ctl_views")
S.led_sent = S.led_sent or {}       -- what each keypad binding was last sent: { [binding] = { colors, state } }

local function plan_room(id) for _, r in ipairs(S.fp.rooms) do if r.id == id then return r end end end
local function room_called(name)
  name = tostring(name or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
  for _, r in ipairs(S.fp.rooms) do if r.name:lower() == name then return r end end
end

--- is automatic control off in this room (itself, or the whole home)?
function S.control_held(room) return not (CT.room_on(ctl(), room)) end

local function ctl_var(r) return r.name .. " Automatic Control" end

-- keypad bindings and per-room variables, kept by room id (persist "ctl_rooms": { slots, names })
local function sync_control()
  if S.fp_unreadable then return end   -- (as sync_rooms: never remove keypad connections for an unreadable plan)
  local known = J.decode(IO.persist_get("ctl_rooms") or "") or {}
  known.slots = known.slots or {}
  known.names = known.names or {}
  local ids = {}
  for _, r in ipairs(S.fp.rooms) do ids[#ids + 1] = r.id end
  local by_room, gone = CT.slots(known.slots, ids)
  for id, slot in pairs(gone) do
    for k = 0, 2 do IO.remove_binding(CT.ROOM_BASE + slot * 3 + k) end
    if known.names[id] then IO.del_var(known.names[id] .. " Automatic Control") end
    known.names[id] = nil
  end
  local LABEL = { enable = "Enable automatic control", disable = "Disable automatic control", toggle = "Toggle automatic control" }
  for _, r in ipairs(S.fp.rooms) do
    local bs = by_room[r.id]
    if bs then
      for _, k in ipairs(CT.KINDS) do
        local name = r.name .. ": " .. LABEL[k]
        IO.add_binding(bs[k], name, "BUTTON_LINK")
        if known.names[r.id] and known.names[r.id] ~= r.name then IO.rename_binding(bs[k], name) end
      end
    end
    if known.names[r.id] and known.names[r.id] ~= r.name then IO.del_var(known.names[r.id] .. " Automatic Control") end
    known.names[r.id] = r.name
    IO.add_var(ctl_var(r), CT.room_on(ctl(), r.id) and "1" or "0", "BOOL")
  end
  IO.persist_set("ctl_rooms", J.encode(known))
  S.ctl_bindings = by_room
  S.led_sent = {}
end

--- keypad LEDs: the colours when they change, and the state (force: all of them again)
local function send_leds(force, only)
  local cfg = ctl()
  local function one(binding, kind, on, why)
    if only and only ~= binding then return end
    local led = CT.led(kind, on, why, cfg.leds)
    local was = S.led_sent[binding] or {}
    local colors = led.on .. "/" .. led.off
    if force or was.colors ~= colors then
      IO.send_to_proxy(binding, "BUTTON_COLORS", { ON_COLOR = { COLOR_STR = led.on }, OFF_COLOR = { COLOR_STR = led.off } }, "NOTIFY")
    end
    if force or was.state ~= led.state then IO.send_to_proxy(binding, "MATCH_LED_STATE", { STATE = led.state }) end
    S.led_sent[binding] = { colors = colors, state = led.state }
  end
  for k, b in pairs(CT.HOME_BINDINGS) do one(b, k, cfg.enabled ~= false, nil) end
  for id, bs in pairs(S.ctl_bindings or {}) do
    local on, why = CT.room_on(cfg, id)
    for k, b in pairs(bs) do one(b, k, on, why) end
  end
end

-- what the companion button shows: enabled / disabled / partial (some rooms off), for the home or one room
local function view_icon(v)
  if v.kind == "plan" then return "plan" end
  if v.kind == "feedback" then return (S.fb and FB.unscored(S.fb, now()) > 0) and "feedback_new" or "feedback" end
  local cfg = ctl()
  if v.room and v.room ~= "" and plan_room(v.room) then return CT.room_on(cfg, v.room) and "enabled" or "disabled" end
  if cfg.enabled == false then return "disabled" end
  for _, r in ipairs(S.fp.rooms) do if cfg.rooms[r.id] == false then return "partial" end end
  return "enabled"
end
local function view_rooms()
  local out = {}
  for _, r in ipairs(S.fp.rooms) do out[#out + 1] = r.id .. "=" .. r.name:gsub("[|=]", " ") end
  return table.concat(out, "|")
end
local function view_floors()
  local out = {}
  for _, f in ipairs(S.fp.floors) do out[#out + 1] = f.id .. "=" .. f.name:gsub("[|=]", " ") end
  return table.concat(out, "|")
end
-- for a Control button's keypad connections (0.4.7): why its room is off ("room" / "home" / ""), and the LED
-- colours ("enabled,disabled,home_off,off"), so its LEDs match the main driver's own
local function view_why(v)
  if v.kind ~= "control" or not (v.room and v.room ~= "" and plan_room(v.room)) then return "" end
  local _, why = CT.room_on(ctl(), v.room)
  return why or ""
end
local function view_leds()
  local l = ctl().leds
  return table.concat({ l.enabled, l.disabled, l.home_off, l.off }, ",")
end
local function view_info(v)
  return { DEVICE_ID = tostring(IO.device_id()), WEB_URL = S.control_url(v), ICON = view_icon(v), ROOMS = view_rooms(), FLOORS = view_floors(),
    WHY = view_why(v), LEDS = view_leds() }
end
local function push_views(info)
  for id, v in pairs(S.ctl_views) do
    local icon, why, leds = view_icon(v), view_why(v), view_leds()
    if info then
      IO.send_to_device(id, "IO_VIEW_INFO", view_info(v))
    elseif icon ~= v.icon or (v.kind == "control" and (why ~= v.why or leds ~= v.leds)) then
      IO.send_to_device(id, "IO_VIEW_STATE", { ICON = icon, WHY = why, LEDS = leds })
    end
    v.icon, v.why, v.leds = icon, why, leds
  end
end
S.push_views = push_views
function S.control_url(v)
  if v and v.kind == "feedback" then
    -- the Feedback button: Auto mode's recent actions, to score
    local q = "view=feedback&v=" .. tostring(v.id or "")
    if v.theme and v.theme ~= "" then q = q .. "&theme=" .. v.theme end
    return "controller://driver/intelligent_occupancy/feedback.html?" .. q
  end
  if v and v.kind == "plan" then
    -- the floorplan button: the plan, locked (nothing on it can be edited), opening on its floor
    local q = "view=plan&v=" .. tostring(v.id or "")
    if v.floor and v.floor ~= "" then q = q .. "&floor=" .. v.floor end
    if v.theme and v.theme ~= "" then q = q .. "&theme=" .. v.theme end
    return "controller://driver/intelligent_occupancy/setup.html?" .. q
  end
  local q = "view=control"
  if v and v.room and v.room ~= "" then q = q .. "&room=" .. v.room end
  if v and v.theme and v.theme ~= "" then q = q .. "&theme=" .. v.theme end
  return "controller://driver/intelligent_occupancy/control.html?" .. q
end

local function ctl_status()
  local cfg, off = ctl(), {}
  for _, r in ipairs(S.fp.rooms) do if cfg.rooms[r.id] == false then off[#off + 1] = r.name end end
  IO.set_var("CONTROL_ENABLED", cfg.enabled ~= false and "1" or "0")
  IO.set_var("CONTROL_OFF_ROOMS", table.concat(off, ", "))
  local text = cfg.enabled == false and "Off for the whole home" or (#off == 0 and "On in every room" or ("On; off in " .. table.concat(off, ", ")))
  if text ~= S.ctl_text then S.ctl_text = text; IO.update_prop("Control Status", text) end
  for _, r in ipairs(S.fp.rooms) do IO.set_var(ctl_var(r), CT.room_on(cfg, r.id) and "1" or "0") end
end

--- change it: on (true / false), target "home" or a list of room ids; why: keypad | programming | page | touchscreen | schedule
function S.control_set(on, target, why)
  local cfg = ctl()
  local changed = CT.set(cfg, on, target)
  if #changed == 0 then return changed end
  local t = now()
  if why == "schedule" then cfg.sched_at = t else cfg.changed_at = t end
  S.settings_unreadable = nil
  save_settings()
  ctl_status()
  send_leds(false)
  push_views(false)
  if S.dev then S.dev.key = S.dev.key + 1 end
  for _, x in ipairs(changed) do
    if x == "home" then
      log(3, "Automatic control %s for the whole home (%s)", on and "on" or "off", why)
      fire(on and "Control Enabled" or "Control Disabled")
    else
      local r = plan_room(x)
      log(3, "Automatic control %s in %s (%s)", on and "on" or "off", r and r.name or x, why)
      IO.set_var("LAST_CONTROL_ROOM", r and r.name or x)
      fire(on and "Room Control Enabled" or "Room Control Disabled")
    end
  end
  return changed
end
function S.control_toggle(target, why)
  local cfg = ctl()
  if target == "home" then return S.control_set(cfg.enabled == false, "home", why) end
  local all_on = true
  for _, id in ipairs(target) do if cfg.rooms[id] == false then all_on = false end end
  return S.control_set(not all_on, target, why)
end

-- the schedule: entries due since it last looked (after a restart, what it missed since the last change by
-- hand or the last entry it ran, up to a day back)
function S.control_tick(t)
  t = t or now()
  local cfg = ctl()
  local from = S.ctl_last or math.max(tonumber(cfg.changed_at) or 0, tonumber(cfg.sched_at) or 0)
  S.ctl_last = t
  for _, x in ipairs(CT.due(cfg.schedule, from, t)) do
    local e = x.entry
    local target = e.target == "home" and "home" or {}
    if e.target ~= "home" then for _, id in ipairs(e.rooms) do if plan_room(id) then target[#target + 1] = id end end end
    if target == "home" or #target > 0 then
      log(3, "Schedule %s at %s: %s", e.id, e.time, e.action)
      S.control_set(e.action == "enable", target, "schedule")
    end
  end
end

local function control_info()
  local cfg, t = ctl(), now()
  local rooms = J.array({})
  for _, r in ipairs(S.fp.rooms) do
    local on, why = CT.room_on(cfg, r.id)
    rooms[#rooms + 1] = { id = r.id, name = r.name, floor = r.floor, on = on, own = cfg.rooms[r.id] ~= false, why = why or J.null }
  end
  local nxt = J.array({})
  for _, e in ipairs(cfg.schedule) do local x = CT.next_run(e, t); if x then nxt[#nxt + 1] = { id = e.id, t = x } end end
  table.sort(nxt, function(a, b) return a.t < b.t end)
  local floors = J.array({})
  for _, f in ipairs(S.fp.floors) do floors[#floors + 1] = { id = f.id, name = f.name } end
  local keypads = J.array({})
  for _, r in ipairs(S.fp.rooms) do local b = (S.ctl_bindings or {})[r.id]; if b then keypads[#keypads + 1] = { room = r.id, name = r.name, enable = b.enable, disable = b.disable, toggle = b.toggle } end end
  return { enabled = cfg.enabled ~= false, rooms = rooms, floors = floors, schedule = cfg.schedule, next = nxt, now = t,
    leds = cfg.leds, keypads = keypads, home_bindings = CT.HOME_BINDINGS,
    touch = { allowed = IO.prop("Touchscreen Control") ~= "Not allowed", pin = (IO.prop("Touchscreen PIN") or "") ~= "" },
    theme = S.settings.ui.theme, version = DRIVER_VERSION }
end
S.control_info = control_info

-- PUT /api/control: { enabled } (the whole home), { room, on }, { toggle = "home" | room id }
local function control_put(b, why)
  if type(b) ~= "table" then return 400, { error = "Unreadable request" } end
  if b.enabled ~= nil then S.control_set(b.enabled == true, "home", why)
  elseif b.room ~= nil then
    if not plan_room(tostring(b.room)) then return 404, { error = "No such room" } end
    S.control_set(b.on == true, { tostring(b.room) }, why)
  elseif b.toggle ~= nil then
    if b.toggle == "home" then S.control_toggle("home", why)
    elseif plan_room(tostring(b.toggle)) then S.control_toggle({ tostring(b.toggle) }, why)
    else return 404, { error = "No such room" } end
  elseif type(b.rooms) == "table" then
    local ids = {}
    for _, id in ipairs(b.rooms) do if plan_room(tostring(id)) then ids[#ids + 1] = tostring(id) end end
    S.control_set(b.on == true, ids, why)
  else return 400, { error = "Say what to change" } end
  return 200, control_info()
end
S.control_put = control_put

-- a keypad button (or REQUEST_BUTTON_COLORS) on one of the Button Link connections
function S.keypad(binding, cmd)
  local target, kind = CT.binding(binding, S.ctl_bindings)
  if cmd == "REQUEST_BUTTON_COLORS" then send_leds(true, target and tonumber(binding) or nil); return true end
  if not target then return false end
  if cmd ~= "DO_CLICK" then return true end
  local tg = target == "home" and "home" or { target }
  if kind == "enable" then S.control_set(true, tg, "keypad")
  elseif kind == "disable" then S.control_set(false, tg, "keypad")
  else S.control_toggle(tg, "keypad") end
  -- the keypad may have changed its own LED on the press: put it right
  local was = S.led_sent[tonumber(binding)]
  if was then was.state = nil end
  send_leds(false)
  return true
end

-- the Composer colour properties win over the saved colours (and are kept in step)
local LED_PROPS = { { "Enabled LED Color", "enabled" }, { "Disabled LED Color", "disabled" }, { "Whole Home Off LED Color", "home_off" }, { "Button Off LED Color", "off" } }
local function leds_from_props()
  local cfg = ctl()
  for _, x in ipairs(LED_PROPS) do
    local h = CT.hex(IO.prop(x[1]))
    if h then cfg.leds[x[2]] = h end
  end
end
S.LED_PROPS = LED_PROPS

function S.control_boot()
  local cfg = ctl()
  if type(cfg.schedule) ~= "table" then cfg.schedule = J.array({}) end
  cfg.rooms = cfg.rooms or {}
  leds_from_props()
  sync_control()
  ctl_status()
  S.ctl_last = nil
  S.control_tick()
  send_leds(true)
  S.ctl_timer = IO.timer(30000, function() S.control_tick() end, true)
  -- the companion buttons registered before the restart get their state straight away
  S.ctl_views = {}
  for vid, x in pairs(J.decode(IO.persist_get("ctl_views") or "") or {}) do
    if tonumber(vid) and type(x) == "table" then
      local v = { id = tonumber(vid) }
      for _, f in ipairs(VIEW_FIELDS) do v[f] = x[f] end
      v.kind = v.kind == "plan" and "plan" or "control"
      S.ctl_views[tonumber(vid)] = v
    end
  end
  push_views(true)
end
--- room variables left behind by rooms renamed or deleted (before 0.3.19 a rename after a restart left the old
--- "<Room> Occupied" in the project): any "... Occupied" or "... Automatic Control" variable that isn't a
--- room's now is deleted. Never while the saved floorplan couldn't be read (the plan in use is then empty).
function S.sweep_room_vars()
  if S.fp_unreadable then return 0 end
  local names = IO.own_vars()
  if not names then return 0 end
  local want = {}
  for _, r in ipairs(S.fp.rooms) do want[r.name .. " Occupied"] = true; want[ctl_var(r)] = true end
  local n = 0
  for _, name in ipairs(names) do
    if (name:match("^.+ Occupied$") or name:match("^.+ Automatic Control$")) and not want[name] then
      IO.del_var(name); n = n + 1
      log(3, "Removed the variable %s (no room of that name now)", name)
    end
  end
  return n
end

function S.control_plan_changed()
  -- rooms that are gone are forgotten
  local cfg = ctl()
  for id in pairs(cfg.rooms) do if not plan_room(id) then cfg.rooms[id] = nil end end
  sync_control()
  ctl_status()
  send_leds(true)
  push_views(true)
end
function S.control_leds_changed() leds_from_props(); S.settings_unreadable = nil; save_settings(); send_leds(false); push_views(false) end

-- the companion Navigator button (drivers/control): it registers, and is told its page and kept up to date
-- what a registered button is and may do: kind control | plan; for a floorplan button, whether its page may
-- switch lights and turn rooms off (its Light Switching and Room Off properties), and whether it starts unlocked
function S.register_view(id, room, theme, t)
  id = tonumber(id)
  if not id then return end
  t = t or {}
  local kind = (t.KIND == "plan" or t.KIND == "feedback") and t.KIND or "control"
  S.ctl_views[id] = { id = id, room = room, theme = theme, kind = kind, floor = t.FLOOR,
    lights = kind == "plan" and t.LIGHTS == "1", roomoff = kind == "plan" and t.ROOMOFF == "1", control = kind == "plan" and t.CONTROL == "1",
    unlocked = t.UNLOCKED == "1" }
  local keep = {}
  for vid, x in pairs(S.ctl_views) do
    local k = {}
    for _, f in ipairs(VIEW_FIELDS) do k[f] = x[f] end
    keep[tostring(vid)] = k
  end
  local text = J.encode(keep)
  if text ~= IO.persist_get("ctl_views") then IO.persist_set("ctl_views", text) end
  local v = S.ctl_views[id]
  v.icon, v.why, v.leds = view_icon(v), view_why(v), view_leds()
  IO.send_to_device(id, "IO_VIEW_INFO", view_info(v))
end

--- programming: the room's name from a command's Room parameter
function S.room_param(tParams)
  local r = room_called(tParams.Room or tParams.ROOM)
  return r and r.id or nil
end

--------------------------------------------------------------------------------
-- Page API
--------------------------------------------------------------------------------
local function device_list()
  local out = J.array({})
  for _, d in ipairs(S.dev.list) do
    out[#out + 1] = { id = d.id, kind = d.kind, name = d.name, room_name = d.room_name or J.null, selected = d.selected == true,
      found = d.found == true, vars = d.vars, vars_by_name = d.vars_by_name == true, door = d.door == true, door_var = d.door_var or J.null,
      fan_var = d.fan_var or J.null, fan_type = d.fan_type or J.null, off_cmd = d.off_cmd or J.null }
    if d.kind == "sensor" then out[#out].held = held_info(d.id) end
  end
  return out
end

local function live_list()
  local out = {}
  for id, l in pairs(S.dev.live) do
    out[tostring(id)] = { level = l.level, motion = l.motion, open = l.open, on = l.on, raw = l.raw, t = l.t, seen = l.seen == true }
  end
  for k, l in pairs(S.scene_live) do out[k] = { on = l.on, t = l.t, seen = true } end
  for id, x in pairs(S.av.live) do if x ~= J.null then out["av:" .. id] = x end end
  -- automatic control: the whole home, and each room (on, and why not: room | home)
  local cfg = S.settings.control
  out["ctl:home"] = { on = cfg.enabled ~= false }
  for _, r in ipairs(S.fp.rooms) do local on, why = CT.room_on(cfg, r.id); out["ctl:" .. r.id] = { on = on, why = why } end
  return out
end

local function issues()
  local out = J.array({})
  if S.fp_unreadable then out[#out + 1] = "The saved floorplan couldn't be read, so this is an empty plan. Saving replaces the saved copies; restoring a backup brings them back." end
  if S.settings_unreadable then out[#out + 1] = "The saved settings couldn't be read, so defaults are in use until you save." end
  if L.model_unreadable then out[#out + 1] = "The learned model couldn't be read. Learning goes on into a new one; Relearn from history (on the Insights tab) rebuilds it from the event log." end
  return out
end

local function state()
  return { version = DRIVER_VERSION, settings = S.settings, mode = S.settings.mode, floorplan = S.fp, devices = device_list(), discovery = S.dev.how,
    live = live_list(), live_key = S.dev.key, checks = S.checks, issues = issues(),
    c4rooms = av_rooms_list(), c4rooms_listed = S.av.listed == true,
    saved = { floorplan = S.fp_saved_at or J.null, has_prev = IO.persist_get("floorplan.prev") ~= nil and IO.persist_get("floorplan.prev") ~= "" },
    now = now() }
end

local IMAGE_MAX = 900000
local function valid_image(s)
  return type(s) == "string" and #s <= IMAGE_MAX and s:match("^data:image/[%a]+;base64,[%w%+/=]+$") ~= nil
end

local function backup()
  local images = {}
  for _, f in ipairs(S.fp.floors) do
    local d = IO.file_read(image_file(f.id))
    if d and d ~= "" and d:match("%S") then images[f.id] = (d:gsub("%s+$", "")) end
  end
  S.tag_lights(true); LG.flush(L.log)
  local logs = {}
  for _, f in ipairs(LG.files()) do logs[f] = IO.fs.read(f) or "" end
  return { kind = "intelligent-occupancy-backup", format = 1, version = DRIVER_VERSION, saved_at = now(),
    settings = S.settings, floorplan = S.fp, images = images, model = L.model, logs = logs, feedback = S.fb }
end

local function restore(b)
  if type(b) ~= "table" or b.kind ~= "intelligent-occupancy-backup" then return 400, { error = "That isn't an Intelligent Occupancy backup file." } end
  local fp, err = FP.clean(b.floorplan)
  if not fp then return 400, { error = "The backup's floorplan can't be used: " .. tostring(err) } end
  local s = default_settings()
  St.merge(s, type(b.settings) == "table" and b.settings or {})
  s.mode = S.settings.mode   -- the mode stays as it is here; change it on the Insights tab
  S.settings_unreadable, S.settings = nil, s
  save_settings(); apply_debug()
  save_floorplan(fp)
  local n = 0
  for _, f in ipairs(fp.floors) do
    local img = type(b.images) == "table" and b.images[f.id] or nil
    if valid_image(img) then IO.file_write(image_file(f.id), img); n = n + 1 else IO.file_write(image_file(f.id), "") end
  end
  -- learning: the backup's model and event log (a backup from before Record mode has neither)
  if type(b.model) == "table" and b.model.v == 1 then L.model, L.model_unreadable = b.model, nil; L.model.devices = L.model.devices or {}; save_model() end
  -- the feedback on Auto mode (a backup from before 0.5.0 has none: the list here is kept)
  local fb = FB.clean(b.feedback)
  if fb then S.fb, S.fb_unreadable = fb, nil; save_feedback() end
  if type(b.logs) == "table" then
    for f, text in pairs(b.logs) do
      if type(f) == "string" and f:match("^events%-%d%d%d%d%-%d%d%-%d%d%.jsonl$") and type(text) == "string" then
        IO.fs.delete(f); if text ~= "" then IO.fs.append(f, text) end
      end
    end
  end
  DV.reread(S.dev, now(), inverted())
  sync_rooms()
  if recording() then build_tracker() end
  log(3, "Backup restored: %d rooms, %d devices, %d pictures", #fp.rooms, #fp.devices, n)
  return 200, state()
end

-- the Feedback page: Auto mode's recent actions (newest first), with names, what each can be scored as, and a summary
local function feedback_info()
  local t = now()
  local d = S.fb
  local items = J.array({})
  for i = #d.items, 1, -1 do
    local it = d.items[i]
    local lights = J.array({})
    for _, l in ipairs(it.lights or {}) do lights[#lights + 1] = { id = l, name = device_name(l), level = it.levels and it.levels[tostring(l)] or J.null } end
    items[#items + 1] = { id = it.id, t = it.t, kind = it.kind, room = it.room or J.null, room_name = it.room and room_name(it.room) or J.null,
      from_name = it.from and room_name(it.from) or J.null, why = it.why or J.null, band = it.band or J.null, lights = lights,
      hint = it.hint or J.null, hint_why = it.hint_why or J.null, score = it.score or J.null, note = it.note or J.null,
      scored_at = it.scored_at or J.null, by = it.by or J.null }
  end
  local scores = {}
  for k, list in pairs(FB.SCORES) do
    local l = J.array({})
    for _, x in ipairs(list) do l[#l + 1] = { id = x[1], label = x[2] } end
    scores[k] = l
  end
  local rooms = J.array({})
  for _, r in ipairs(S.fp.rooms) do rooms[#rooms + 1] = { id = r.id, name = r.name } end
  local sm = FB.summary(d, t, 7)
  for _, a in ipairs(sm.advice) do a.room_name = room_name(a.room) end
  return { key = d.rev, version = DRIVER_VERSION, now = t, mode = S.settings.mode, auto = autoing() == true, paused = S.paused(),
    items = items, scores = scores, rooms = rooms, summary = sm, unreadable = S.fb_unreadable == true,
    touch = { allowed = IO.prop("Touchscreen Feedback") ~= "Not allowed" }, theme = S.settings.ui.theme }
end
--- GET /api/feedback, PUT /api/feedback { id, score, note }, POST /api/feedback/missed { room, what, note };
--- by: "composer" or "touchscreen". nil when it's another path.
local function feedback_api(method, path, query, body, by)
  if path ~= "/api/feedback" and path ~= "/api/feedback/missed" then return nil end
  if method == "GET" and path == "/api/feedback" then
    if query.key and tonumber(query.key) == S.fb.rev then return 200, { same = true, key = S.fb.rev } end
    return 200, feedback_info()
  end
  if by == "touchscreen" and IO.prop("Touchscreen Feedback") == "Not allowed" then
    return 403, { error = "Scoring from touchscreens is switched off in the driver's Touchscreen Feedback property." }
  end
  local b = J.decode(body or "")
  if type(b) ~= "table" then return 400, { error = "Unreadable" } end
  local it, err
  if method == "PUT" and path == "/api/feedback" then
    local score = b.score
    if score == J.null or score == false then score = "" end
    it, err = FB.score(S.fb, b.id, score ~= nil and tostring(score) or nil, b.note, by, now())
  elseif method == "POST" and path == "/api/feedback/missed" then
    local room = tostring(b.room or "")
    local known = room == ""
    for _, r in ipairs(S.fp.rooms) do if r.id == room then known = true end end
    if not known then return 404, { error = "No such room" } end
    it, err = FB.missed(S.fb, room ~= "" and room or nil, tostring(b.what or ""), b.note, by, now())
  else return 405, { error = "Not allowed" } end
  if not it then return 400, { error = err } end
  log(3, "Feedback (%s): %s %s in %s: %s", by, it.kind, os.date("%H:%M", it.t), it.room and room_name(it.room) or "the home", tostring(it.score or "not scored"))
  S.fb_unreadable = nil   -- a person's score: the list is theirs now, save it
  save_feedback()
  push_views(false)
  return 200, feedback_info()
end

local function api_request(method, path, query, body)
  local function decoded()
    local b = J.decode(body or "")
    if type(b) ~= "table" then return nil end
    return b
  end
  if method == "GET" and path == "/api/state" then return 200, state() end
  local fs_, fd_ = feedback_api(method, path, query, body, query._nav and "touchscreen" or "composer")
  if fs_ then return fs_, fd_ end
  -- the Floorplan tab in Composer: the locked plan as the Floorplan button shows it, with everything allowed
  if path == "/api/view" or path == "/api/view/prefs" or path == "/api/light" or path == "/api/room/control" or path == "/api/room/off" then
    local vs, vd = S.view_api(method, path, body, nil, true)
    if vs then return vs, vd end
  end
  if method == "GET" and path == "/api/live" then
    if query.key and tonumber(query.key) == S.dev.key then return 200, { same = true, key = S.dev.key } end
    return 200, { key = S.dev.key, live = live_list(), checks = S.checks }
  end
  if path == "/api/prefs" then
    if method == "PUT" then
      local b = decoded() or {}
      if b.theme == "light" or b.theme == "dark" then S.settings.ui.theme = b.theme; save_settings() end
    end
    return 200, { theme = S.settings.ui.theme }
  end
  if path == "/api/settings" then
    if method == "PUT" then
      local b = decoded()
      if not b then return 400, { error = "Unreadable settings" } end
      if b.debug and DEBUG_LEVELS[b.debug] then S.settings.debug = b.debug; IO.update_prop("Debug Level", b.debug) end
      if type(b.setup) == "table" then
        if b.setup.snap ~= nil then S.settings.setup.snap = b.setup.snap ~= false end
        if b.setup.idle_pulse ~= nil then S.settings.setup.idle_pulse = b.setup.idle_pulse ~= false end
        -- what the Setup tab's plan shows (names, doors, lights and sensors as device / name / both, AV, control)
        if type(b.setup.show) == "table" and S.clean_show then S.settings.setup.show = S.clean_show(b.setup.show) end
      end
      S.settings_unreadable = nil
      save_settings(); apply_debug()
    end
    return 200, S.settings
  end
  if method == "PUT" and path == "/api/floorplan" then
    local b = decoded()
    if not b or type(b.floorplan) ~= "table" then return 400, { error = "Unreadable floorplan" } end
    if not b.force and tonumber(b.base_rev) ~= tonumber(S.fp.rev) then
      return 409, { error = "The floorplan was saved from another page since you opened it.", rev = S.fp.rev }
    end
    local fp, err = FP.clean(b.floorplan)
    if not fp then return 400, { error = err } end
    save_floorplan(fp)
    DV.reread(S.dev, now(), inverted())   -- a sensor's Invert setting may have changed
    update_checks()
    log(3, "Floorplan saved: %d floors, %d rooms, %d openings, %d devices", #fp.floors, #fp.rooms, #fp.openings, #fp.devices)
    return 200, { rev = S.fp.rev, saved_at = S.fp_saved_at, floorplan = S.fp, checks = S.checks, live = live_list(), live_key = S.dev.key }
  end
  if method == "POST" and path == "/api/floorplan/revert" then
    local data = St.load("floorplan.prev")
    local fp = data and FP.clean(data)
    if not fp then return 404, { error = "There is no earlier save to go back to." } end
    St.clear("floorplan.prev")
    S.fp_saved_at = nil   -- so this save doesn't become the new "previous"
    save_floorplan(fp)
    return 200, state()
  end
  if path == "/api/floorplan/image" then
    local id = tostring(query.floor or "")
    local ok = false
    for _, f in ipairs(S.fp.floors) do if f.id == id then ok = true end end
    if not ok then return 404, { error = "No such floor" } end
    if method == "PUT" then
      local b = decoded() or {}
      if b.data == nil or b.data == "" then IO.file_write(image_file(id), ""); return 200, { floor = id, data = J.null } end
      if not valid_image(b.data) then return 400, { error = "The picture must be a PNG or JPEG under 650 KB." } end
      if not IO.file_write(image_file(id), b.data) then return 500, { error = "The picture couldn't be saved on the controller." } end
      return 200, { floor = id, saved = true }
    end
    local d = IO.file_read(image_file(id))
    d = d and d:gsub("%s+$", "") or ""
    return 200, { floor = id, data = d ~= "" and d or J.null }
  end
  if method == "GET" and path == "/api/scenes" then
    local heard = J.array({})
    local listening = S.scene_listen and now() < S.scene_listen.until_t
    for _, x in ipairs(listening and S.scene_listen.heard or {}) do
      heard[#heard + 1] = { agent = x.agent, id = x.id, kind = x.kind, t = x.t, known = plan_scene(x.agent, x.id) ~= nil }
    end
    return 200, { agents = S.agents or S.find_agents(), listening = listening and { until_t = S.scene_listen.until_t, heard = heard } or J.null,
      tried = S.scene_tried or J.array({}), live = live_list(), registered = (function() local n = 0 for _, v in pairs(S.scene_events) do if v then n = n + 1 end end return n end)() }
  end
  if method == "POST" and path == "/api/scenes/discover" then return 200, S.discover_scenes() end
  if method == "POST" and path == "/api/scenes/listen" then
    local b = decoded() or {}
    if b.on == false then S.scene_listen = nil
    else
      local agents = {}
      if tonumber(b.agent) then agents = { tonumber(b.agent) } else for _, a in ipairs(S.find_agents()) do agents[#agents + 1] = a.id end end
      if #agents == 0 then return 404, { error = "No Advanced Lighting agent found in the project. Type its device id to listen to it." } end
      S.scene_listen = { until_t = now() + SC.LISTEN_S, agents = agents, heard = {} }
      IO.timer(SC.LISTEN_S * 1000 + 1000, function() sync_scene_events() end, false)
    end
    sync_scene_events()
    return 200, { listening = S.scene_listen ~= nil }
  end
  if method == "POST" and path == "/api/scenes/run" then
    local b = decoded() or {}
    local agent, id = tonumber(b.agent), tonumber(b.id)
    if not agent or not id then return 400, { error = "Which agent and scene?" } end
    local ok, err = S.run_scene(agent, id, b.action)
    if not ok then return 400, { error = err } end
    return 200, { ok = true }
  end
  -- door devices: every other device in the project, one device's variables, and the chosen list
  if method == "GET" and path == "/api/project/devices" then
    local skip = { [IO.device_id()] = true }
    -- (for fans: lights too, as a fan on a light driver)
    for _, d in ipairs(S.dev.list) do if not (d.door or (query["for"] == "fan" and (d.kind == "light" or d.kind == "fan"))) then skip[d.id] = true end end
    local out = J.array({})
    for id, v in pairs(IO.all_devices() or {}) do
      id = tonumber(id)
      if id and not skip[id] and type(v) == "table" and #out < 1000 then
        out[#out + 1] = { id = id, name = v.deviceName or v.name or ("Device " .. id), room = v.roomName or J.null, driver = v.driverFileName or J.null }
      end
    end
    table.sort(out, function(a, b) return tostring(a.name):lower() < tostring(b.name):lower() end)
    return 200, { devices = out, can_list = IO.all_devices() ~= nil }
  end
  if method == "GET" and path == "/api/project/vars" then
    local id = tonumber(query.id)
    if not id then return 400, { error = "Which device?" } end
    local out = J.array({})
    for vid, v in pairs(IO.device_vars(id) or {}) do
      if type(v) == "table" and tonumber(vid) then
        out[#out + 1] = { id = tonumber(vid), name = tostring(v.name or v.varName or vid), value = v.value ~= nil and tostring(v.value) or (IO.get_device_var(id, vid) or "") }
      end
    end
    table.sort(out, function(a, b) return a.id < b.id end)
    return 200, { id = id, name = IO.device_name(id) or ("Device " .. id), vars = out }
  end
  if method == "PUT" and path == "/api/doors" then
    local b = decoded() or {}
    if type(b.doors) ~= "table" then return 400, { error = "Unreadable list" } end
    local list, seen = J.array({}), {}
    for _, x in ipairs(b.doors) do
      local id = tonumber(type(x) == "table" and x.id)
      local var = type(x) == "table" and x.var ~= nil and tostring(x.var) or ""
      if id and id > 0 and var ~= "" and #var <= 80 and not seen[id] and #list < 40 then
        seen[id] = true
        list[#list + 1] = { id = math.floor(id), var = var, name = type(x.name) == "string" and x.name:sub(1, 80) or nil }
      end
    end
    S.settings.doors = list
    save_settings()
    S.discover()
    return 200, state()
  end
  -- a light's level in a room at a time of day, set by hand (level null: back to the learned level)
  if method == "PUT" and path == "/api/levels" then
    local b = decoded() or {}
    local room, band = tostring(b.room or ""), tostring(b.band or "")
    if not plan_room_of(room) then return 400, { error = "Which room?" } end
    local okb = false
    for _, k in ipairs(B.all(S.settings.learn.bands)) do if k == band then okb = true end end
    if not okb then return 400, { error = "Which time of day?" } end
    local light = b.light
    if type(light) ~= "number" and not (type(light) == "string" and light:match("^[%w_]+$")) then return 400, { error = "Which light?" } end
    local lv = b.level
    if lv ~= nil and lv ~= J.null then
      lv = tonumber(lv)
      if not lv or lv < 0 or lv > 100 then return 400, { error = "A level from 0 to 100%" } end
      lv = math.floor(lv + 0.5)
    else lv = nil end
    S.settings.levels = type(S.settings.levels) == "table" and S.settings.levels or {}
    light = tonumber(light) and math.floor(tonumber(light)) or light   -- (201, not 201.0)
    local key = room .. "|" .. tostring(light)
    local o = type(S.settings.levels[key]) == "table" and S.settings.levels[key] or {}
    -- all = true: every time of day (0.6.12)
    if b.all == true then for _, k in ipairs(B.all(S.settings.learn.bands)) do o[k] = lv end else o[band] = lv end
    S.settings.levels[key] = next(o) and o or nil
    save_settings()
    log(3, "%s in %s, %s: %s", device_name(tonumber(light) or light), room_name(room), b.all == true and "every time of day" or B.label(band, S.settings.learn.bands), lv and (lv == 0 and "kept off (0%, set by hand)" or (lv .. "% (set by hand)")) or "the learned level")
    return 200, insights()
  end
  -- a room's times at a time of day, set by hand (0.6.11): what = "empty" (how long a still room counts as occupied)
  -- or "dwell" (it stays occupied at least this long; 0 = no dwell then); minutes null: back to learned / the Setup panel's
  if method == "PUT" and path == "/api/room-times" then
    local b = decoded() or {}
    local room, band = tostring(b.room or ""), tostring(b.band or "")
    if not plan_room_of(room) then return 400, { error = "Which room?" } end
    local okb = false
    for _, k in ipairs(B.all(S.settings.learn.bands)) do if k == band then okb = true end end
    if not okb then return 400, { error = "Which time of day?" } end
    local kind = (b.what == "empty" and "timers") or (b.what == "dwell" and "dwells") or nil
    if not kind then return 400, { error = "Which time?" } end
    local v = b.minutes
    if v ~= nil and v ~= J.null then
      v = tonumber(v)
      local lo = kind == "timers" and 1 or 0
      if not v or v < lo or v > 240 then return 400, { error = ("From %d to 240 minutes"):format(lo) } end
      v = math.floor(v + 0.5)
    else v = nil end
    S.settings[kind] = type(S.settings[kind]) == "table" and S.settings[kind] or {}
    local o = type(S.settings[kind][room]) == "table" and S.settings[kind][room] or {}
    if b.all == true then for _, k in ipairs(B.all(S.settings.learn.bands)) do o[k] = v end else o[band] = v end   -- (0.6.12)
    S.settings[kind][room] = next(o) and o or nil
    save_settings()
    log(3, "%s, %s: %s %s", room_name(room), b.all == true and "every time of day" or B.label(band, S.settings.learn.bands), kind == "timers" and "counts as empty after" or "dwell time",
      v and (v .. " min (set by hand)") or (kind == "timers" and "the learned time" or "the Setup panel's"))
    return 200, insights()
  end
  if method == "PUT" and path == "/api/fans" then
    local b = decoded() or {}
    if type(b.fans) ~= "table" then return 400, { error = "Unreadable list" } end
    local list, seen = J.array({}), {}
    for _, x in ipairs(b.fans) do
      local id = tonumber(type(x) == "table" and x.id)
      local var = type(x) == "table" and x.var ~= nil and tostring(x.var) or ""
      local off = type(x) == "table" and type(x.off) == "string" and x.off:gsub("[^%w_%-]", "") or ""
      if id and id > 0 and var ~= "" and #var <= 80 and not seen[id] and #list < 40 then
        seen[id] = true
        local ty = DV.FAN_TYPES[x.type] and x.type or "button"
        list[#list + 1] = { id = math.floor(id), var = var, type = ty, off = off ~= "" and off:sub(1, 40) or DV.FAN_OFF[ty],
          name = type(x.name) == "string" and x.name:sub(1, 80) or nil }
      end
    end
    S.settings.fans = list
    save_settings()
    S.discover()
    return 200, state()
  end
  if method == "POST" and path == "/api/devices/refresh" then
    S.discover()
    S.av_discover()
    return 200, state()
  end
  if method == "GET" and path == "/api/insights" then return 200, insights() end
  if method == "GET" and path == "/api/control" then
    if query.key and tonumber(query.key) == S.dev.key then return 200, { same = true, key = S.dev.key } end
    local c = S.control_info(); c.key = S.dev.key
    return 200, c
  end
  if method == "PUT" and path == "/api/control" then return S.control_put(decoded(), query._nav and "touchscreen" or "page") end
  if method == "PUT" and path == "/api/control/schedule" then
    local b = decoded() or {}
    local rooms = {}
    for _, r in ipairs(S.fp.rooms) do rooms[r.id] = true end
    local list, err = CT.clean_schedule(b.schedule, rooms)
    if not list then return 400, { error = err } end
    local cfg = S.settings.control
    cfg.schedule = list
    cfg.sched_at = now()   -- a new schedule doesn't run what it would have done earlier today
    S.ctl_last = now()
    S.settings_unreadable = nil
    save_settings()
    return 200, S.control_info()
  end
  if method == "PUT" and path == "/api/mode" then
    local b = decoded() or {}
    local ok, err = set_mode(tostring(b.mode or ""), b.force and "force" or "page")
    if not ok then return 409, { error = err } end
    return 200, insights()
  end
  if method == "PUT" and path == "/api/auto/pause" then
    local b = decoded() or {}
    if b.resume then S.resume(query._nav and "touchscreen" or "page") else S.pause(b.minutes, query._nav and "touchscreen" or "page") end
    return 200, insights()
  end
  if method == "PUT" and path == "/api/learning/settings" then
    local b = decoded() or {}
    local ls = S.settings.learn
    if b.fade_days ~= nil then local v = tonumber(b.fade_days); if not v or v < 7 or v > 120 then return 400, { error = "Fade: 7 to 120 days" } end; ls.fade_days = v; IO.update_prop("Learning Fade (days)", tostring(v)) end
    if b.vacancy_min ~= nil or b.vacancy_max ~= nil then
      local lo, hi = tonumber(b.vacancy_min or ls.vacancy_min), tonumber(b.vacancy_max or ls.vacancy_max)
      if not lo or not hi or lo < 1 or hi > 120 or lo > hi then return 400, { error = "Vacancy: shortest 1 minute or more, longest up to 120, shortest no longer than longest" } end
      ls.vacancy_min, ls.vacancy_max = lo, hi
    end
    if type(b.auto) == "table" then
      local a = S.settings.auto
      for _, x in ipairs(AUTO_PROPS) do
        local v = b.auto[x[2]]
        if v ~= nil then
          v = tonumber(v)
          if not v or v < x[3] or v > x[4] then return 400, { error = string.format("%s: %d to %d", x[1], x[3], x[4]) } end
          a[x[2]] = v; IO.update_prop(x[1], tostring(v))
        end
      end
      for _, x in ipairs(AUTO_YESNO) do
        if b.auto[x[2]] ~= nil then a[x[2]] = b.auto[x[2]] == true; IO.update_prop(x[1], a[x[2]] and "Yes" or "No") end
      end
    end
    if b.bands ~= nil then
      local e, err = B.clean(b.bands)
      if not e then return 400, { error = err } end
      ls.bands = J.array(e)
    end
    S.settings_unreadable = nil
    save_settings()
    return 200, insights()
  end
  if method == "POST" and path == "/api/learning/relearn" then
    if not S.relearn() then return 409, { error = "Already relearning" } end
    return 200, insights()
  end
  if method == "POST" and path == "/api/learning/forget" then
    local b = decoded() or {}
    if b.room then
      local found = false
      for _, r in ipairs(S.fp.rooms) do if r.id == b.room then found = true end end
      if not found then return 404, { error = "No such room" } end
      S.forget(b.room)
    elseif b.all == true then S.forget(nil)
    else return 400, { error = "Say which room, or all" } end
    return 200, insights()
  end
  if method == "GET" and path == "/api/backup" then return 200, backup() end
  if method == "PUT" and path == "/api/backup" then
    local b = decoded()
    if not b then return 400, { error = "The backup file couldn't be read." } end
    return restore(b)
  end
  return 404, { error = "Not found: " .. tostring(path) }
end

local function run_api(fn, method, target, body)
  target = tostring(target or "")
  local path, q = target:match("^([^?]*)%??(.*)$")
  local ok, st, data = pcall(fn, method, path, HTTP.parse_query(q), body)
  if not ok then log(1, "Page request %s: %s", target, tostring(st)); return J.encode({ status = 500, data = { error = "Internal error" } }) end
  return J.encode({ status = st, data = data })
end

-- Composer tabs: everything.
function S.ui_request(method, target, body) return run_api(api_request, method, target, body) end

-- Navigator web views (touchscreens, the app): reading only, plus the light/dark choice.
local NAV_ALLOWED = { ["GET /api/state"] = true, ["GET /api/live"] = true, ["GET /api/prefs"] = true, ["PUT /api/prefs"] = true,
  ["GET /api/floorplan/image"] = true, ["GET /api/insights"] = true }
NAV_ALLOWED["GET /api/control"] = true

-- The floorplan button's page (Intelligent Occupancy Floorplan): its view settings, and switching lights and
-- turning rooms off where that button's properties allow it. from = the button the request came through
-- (REPLY_TO), nil for this driver's own button (which may look, not switch).
--- which Floorplan button a page request belongs to:
---   1. the button it came through (REPLY_TO). The button also says what it is and may do (KIND, LIGHTS,
---      ROOMOFF, CONTROL, UNLOCKED), so it's known even when its registration was lost;
---   2. else the button the page says it belongs to (BTN, ?v= on its address), if registered;
---   3. else, for a floorplan page (VIEW=plan), the only Floorplan button registered.
--- nil: this driver's own button (or a page that can't be placed: it may look, not switch).
function S.nav_button(t)
  local from = tonumber(t.REPLY_TO)
  if from then
    if t.KIND == "plan" then
      local v = S.ctl_views[from]
      local fresh = not v or v.kind ~= "plan" or v.lights ~= (t.LIGHTS == "1") or v.roomoff ~= (t.ROOMOFF == "1") or v.control ~= (t.CONTROL == "1")
      if fresh then
        log(3, "Floorplan button %d: known from its page's requests", from)
        S.register_view(from, "", t.THEME or "", { KIND = "plan", LIGHTS = t.LIGHTS, ROOMOFF = t.ROOMOFF, CONTROL = t.CONTROL, UNLOCKED = t.UNLOCKED, FLOOR = t.FLOOR })
      end
    end
    return from
  end
  local btn = tonumber(t.BTN)
  if btn and S.ctl_views[btn] and S.ctl_views[btn].kind == "plan" then return btn end
  if t.VIEW == "plan" then
    local only, n = nil, 0
    for id, v in pairs(S.ctl_views) do if v.kind == "plan" then only = id; n = n + 1 end end
    if n == 1 then return only end
    if not S.nav_unplaced then S.nav_unplaced = true; log(2, "A floorplan page's requests can't be matched to a Floorplan button (%d registered): it can look, not switch", n) end
  end
  return nil
end

local SHOW_KEYS = { "names", "doors", "lights", "sensors", "av", "control" }
local SHOW_MODES = { both = true, device = true, name = true }   -- lights and sensors: the device and its name, either one
local CTL_MODES = { pill = true, caption = true }   -- control: the room's name in a pill, or a dot and a caption (0.6.6)
--- what a page asks the plan to show: { [key] = true / false, or for lights and sensors (and control) a mode }
function S.clean_show(t)
  local show = {}
  if type(t) ~= "table" then return show end
  for _, k in ipairs(SHOW_KEYS) do
    local v = t[k]
    if v ~= nil then
      if (k == "lights" or k == "sensors") and SHOW_MODES[v] then show[k] = v
      elseif k == "control" and CTL_MODES[v] then show[k] = v
      else show[k] = v ~= false end
    end
  end
  return show
end
local function view_api(method, path, body, from, composer)
  local v = from and S.ctl_views[from] or nil
  local plan = v and v.kind == "plan" and v or nil
  local key = tostring(from or "main")
  -- Composer's Floorplan tab: as a Floorplan button allowed everything (Composer isn't a touchscreen)
  if composer then plan, key = { kind = "plan", lights = true, roomoff = true, control = true, unlocked = false, composer = true }, "composer" end
  S.settings.ui.views = S.settings.ui.views or {}
  if method == "GET" and path == "/api/view" then
    return 200, { kind = plan and "plan" or "view", lights = plan and plan.lights == true or false, roomoff = plan and plan.roomoff == true or false,
      control = plan and plan.control == true and (plan.composer or IO.prop("Touchscreen Control") ~= "Not allowed") or false,
      unlocked = plan and plan.unlocked == true or false, prefs = S.settings.ui.views[key] or J.null, button = from or J.null }
  end
  if method == "PUT" and path == "/api/view/prefs" then
    local b = J.decode(body or "")
    if type(b) ~= "table" then return 400, { error = "Unreadable" } end
    local show = S.clean_show(b.show)
    local op = tonumber(b.opacity)
    local sc = tonumber(b.scale)
    S.settings.ui.views[key] = { show = show, picture = b.picture == nil and J.null or b.picture == true,
      opacity = op and math.max(0, math.min(1, op)) or J.null, scale = sc and math.max(0.5, math.min(2.5, sc)) or J.null,
      -- the lock as the viewer left it (nil until it has been used: the button's Switching At Start)
      unlocked = J.null }
    if type(b.unlocked) == "boolean" then S.settings.ui.views[key].unlocked = b.unlocked end   -- (false is kept too)
    S.settings_unreadable = nil
    save_settings()
    return 200, S.settings.ui.views[key]
  end
  if method == "POST" and path == "/api/light" then
    if not (plan and plan.lights) then return 403, { error = "Switching lights isn't allowed from this button (its Light Switching property)." } end
    local b = J.decode(body or "") or {}
    local d = S.dev.by_id[tonumber(b.id) or -1]
    if not d or d.kind ~= "light" then return 404, { error = "No such light" } end
    local on = b.on
    if on == nil then on = ((S.dev.live[d.id] or {}).level or 0) == 0 end
    -- SDK CHECK: the light proxy's ON and OFF commands (ON goes to the light's usual on level)
    IO.send_to_device(d.id, on and "ON" or "OFF", {})
    log(3, "%s turned %s from a touchscreen (%s)", d.name, on and "on" or "off", key)
    return 200, { ok = true, on = on }
  end
  if method == "POST" and path == "/api/room/control" then
    if not (plan and plan.control) then return 403, { error = "Turning rooms' automatic control on and off isn't allowed from this button (its Room Control property)." } end
    if not plan.composer and IO.prop("Touchscreen Control") == "Not allowed" then return 403, { error = "Turning automatic control on and off from touchscreens is switched off (the Intelligent Occupancy driver's Touchscreen Control property)." } end
    local b = J.decode(body or "") or {}
    local room = tostring(b.room or "")
    local known = false
    for _, r in ipairs(S.fp.rooms) do if r.id == room then known = true end end
    if not known then return 404, { error = "No such room" } end
    S.control_toggle({ room }, plan.composer and "page" or "touchscreen")
    local on, why = CT.room_on(S.settings.control, room)
    return 200, { on = on, why = why or J.null }
  end
  if method == "POST" and path == "/api/room/off" then
    if not (plan and plan.roomoff) then return 403, { error = "Turning rooms off isn't allowed from this button (its Room Off property)." } end
    local b = J.decode(body or "") or {}
    local link = S.av.links[tostring(b.room or "")]
    if not link then return 404, { error = "That room has no Control4 room linked for its audio and video." } end
    -- SDK CHECK (from the Energy Dashboard driver): ROOM_OFF turns the room's audio and video off, as Room Off does
    IO.send_to_device(link.id, "ROOM_OFF", {})
    log(3, "Room off for %s from a touchscreen (%s)", link.name, key)
    return 200, { ok = true }
  end
  return nil
end

S.view_api = view_api

local function nav_api(method, path, query, body)
  local vs, vd = view_api(method, path, body, S.nav_from)
  if vs then return vs, vd end
  local fs_, fd_ = feedback_api(method, path, query, body, "touchscreen")
  if fs_ then return fs_, fd_ end
  if method == "PUT" and path == "/api/control" then
    -- turning control on and off from a touchscreen: the Touchscreen Control property, and its PIN if set
    if IO.prop("Touchscreen Control") == "Not allowed" then return 403, { error = "Turning automatic control on and off from touchscreens is switched off in the driver's Touchscreen Control property." } end
    local pin = IO.prop("Touchscreen PIN") or ""
    local b = J.decode(body or "")
    if pin ~= "" and (type(b) ~= "table" or tostring(b.pin or "") ~= pin) then
      return 403, { error = (type(b) == "table" and b.pin) and "Wrong PIN" or "PIN needed", pin = true }
    end
    query._nav = true
    return api_request(method, path, query, body)
  end
  if not NAV_ALLOWED[method .. " " .. path] then return 403, { error = "Changes can only be made from the Setup tab in Composer." } end
  return api_request(method, path, query, body)
end
function S.nav_request(method, target, body) return run_api(nav_api, method, target, body) end

function UIRequest(strCommand, tParams)
  if strCommand ~= "IO_API" then return "" end
  tParams = tParams or {}
  return S.ui_request(tParams.METHOD, tParams.PATH, tParams.BODY)
end

--------------------------------------------------------------------------------
-- Commands
--------------------------------------------------------------------------------
-- The learning report (Composer action): what's needed to see why a room learns slowly, written to the Lua log one
-- line of JSON at a time, so it can be copied from Composer's Lua Output when its tab browser won't download or copy.
-- Rooms: their settings, sensors and visits by time band; sensors: their rooms, learning state and how many motions
-- each reported in the last 7 days; lights: their rooms. No pictures, no event log.
-- a room's learned lights, every time band: { { band, light, name, p (% of visits turned on), n (visits), level, linked, programmed } }
local function room_links(room)
  local out = J.array({})
  for _, key in ipairs(B.all(S.settings.learn.bands)) do
    for _, x in ipairs(MD.links(L.model, key, room)) do
      if x.n > 0 then
        out[#out + 1] = { band = key, light = x.light, name = device_name(x.light), p = math.floor(x.p * 100 + 0.5), n = math.floor(x.n * 10 + 0.5) / 10,
          level = x.level or J.null, set = level_set(room, x.light, key) or J.null, linked = x.linked == true or (level_set(room, x.light, key) or 0) > 0, learned = x.linked == true, programmed = (L.tracker and L.tracker.programmed[x.light]) == true }
      end
    end
  end
  return out
end
function S.report()
  local t, m = now(), L.model
  local out = {}
  local function line(x) out[#out + 1] = J.encode(x) end
  line({ report = "intelligent-occupancy", version = DRIVER_VERSION, at = stamp(t), mode = S.settings.mode,
    recording_since = (S.settings.started_at or 0) > 0 and stamp(S.settings.started_at) or J.null,
    model_unreadable = L.model_unreadable == true, fade_days = S.settings.learn.fade_days, bands = S.settings.learn.bands })
  -- motions per sensor (and openings per contact) over the last 7 days of the log
  local counts, days = {}, 0
  local cut = "events-" .. os.date("%Y-%m-%d", t - 6 * 86400) .. ".jsonl"
  for _, f in ipairs(LG.files()) do
    if f >= cut then
      days = days + 1
      for _, ev in ipairs(LG.read(f)) do
        local id = ev.s or ev.c
        if id and (ev.m == 1 or ev.o == 1) then counts[tostring(id)] = (counts[tostring(id)] or 0) + 1 end
      end
    end
  end
  local pr = MD.progress(m)
  for _, r in ipairs(S.fp.rooms) do
    local sensors = {}
    for _, d in ipairs(S.fp.devices) do
      if d.kind == "sensor" then for _, c in ipairs(d.covers or {}) do if c == r.id then sensors[#sensors + 1] = d.id end end end
      if d.kind == "contact" and d.room == r.id then sensors[#sensors + 1] = d.id end
    end
    local bands = {}
    for key, b in pairs(m.bands) do local x = b.rooms[r.id]; if x and x.visits >= 0.05 then bands[key] = math.floor(x.visits * 10 + 0.5) / 10 end end
    local p = pr.rooms[r.id] or { visits = 0, share = 0 }
    line({ room = r.id, name = r.name, type = r.type, floor = r.floor, sensors = J.array(sensors),
      watched_through = r.via or J.null, manual_only = r.manual_only == true, dwell = r.dwell or J.null,
      fan_dwell = r.fan_dwell or J.null, fan_runon = r.fan_runon or J.null,
      until_exit = r.until_exit == true, control = CT.room_on(S.settings.control, r.id) and true or false,
      occupied = L.tracker and L.tracker.occupied[r.id] == true or false,
      visits = math.floor(p.visits * 10 + 0.5) / 10, progress = math.floor(p.share * 100 + 0.5), visits_by_band = bands,
      auto = room_policy(r.id), links = room_links(r.id),
      timers_set = S.settings.timers and S.settings.timers[r.id] or J.null, dwells_set = S.settings.dwells and S.settings.dwells[r.id] or J.null })
  end
  for _, d in ipairs(S.fp.devices) do
    local x = m.devices[tostring(d.id)] or {}
    if d.kind == "sensor" or d.kind == "contact" then
      local live = S.dev.live[d.id] or {}
      line({ sensor = d.id, name = device_name(d.id), kind = d.kind, covers = J.array(d.covers or {}), room = d.room or J.null,
        opening = d.opening or J.null, invert = d.invert == true, state = x.state or "learning", starts = x.starts or 0,
        checks = x.checks or 0, agree = x.agree or 0, hold = (MD.hold(m, d.id)) or J.null,
        motions_7d = counts[tostring(d.id)] or 0, raw = live.raw or J.null,
        now = d.kind == "sensor" and (live.motion == nil and J.null or (live.motion and "motion" or "clear")) or (live.open == nil and J.null or (live.open and "open" or "closed")),
        found = S.dev.by_id[d.id] ~= nil })
    elseif d.kind == "fan" then
      local dv, live = S.dev.by_id[d.id] or {}, S.dev.live[d.id] or {}
      line({ fan = d.id, name = device_name(d.id), room = d.room or J.null, type = dv.fan_type or J.null, var = dv.fan_var or J.null,
        off = dv.off_cmd or J.null, invert = d.invert == true, raw = live.raw or J.null, running = live.on == nil and J.null or live.on,
        found = S.dev.by_id[d.id] ~= nil })
    elseif d.kind == "light" then
      line({ light = d.id, name = device_name(d.id), room = d.room or J.null, shared = J.array(d.shared or {}),
        type = d.light_type or J.null, programmed = d.programmed == true, state = x.state or "learning",
        found = S.dev.by_id[d.id] ~= nil })
    end
  end
  -- found in the project but not on the plan: their motions and changes aren't learned from
  local placed, unplaced = {}, {}
  for _, d in ipairs(S.fp.devices) do placed[d.kind .. ":" .. d.id] = true end
  for _, d in ipairs(S.dev.list) do if not placed[d.kind .. ":" .. d.id] then unplaced[#unplaced + 1] = { id = d.id, kind = d.kind, name = d.name or J.null, c4_room = d.room_name or J.null } end end
  line({ not_placed = J.array(unplaced) })
  line({ log_days = days, log_files = #LG.files(), events_learned = m.n, ["end"] = true })
  return out
end

local ACTIONS = {}
ACTIONS.LEARNING_REPORT = function()
  local lines = S.report()
  print("---- Intelligent Occupancy learning report: copy from here ----")
  for _, l in ipairs(lines) do print(l) end
  print("---- end of the report ----")
  log(1, "Learning report: %d lines written to the Lua Output", #lines)
end
ACTIONS.REFRESH_DEVICES = function() S.discover() end
ACTIONS.ENABLE_CONTROL = function() S.control_set(true, "home", "composer") end
ACTIONS.DISABLE_CONTROL = function() S.control_set(false, "home", "composer") end
ACTIONS.RELEARN_FROM_HISTORY = function() S.relearn() end
ACTIONS.PAUSE_AUTOMATION = function() S.pause(nil, "composer") end
ACTIONS.RESUME_AUTOMATION = function() S.resume("composer") end
ACTIONS.CHECK_SETUP = function()
  update_checks()
  log(1, "Setup checks: %s", S.checks.summary)
  for _, b in ipairs(S.checks.blocks) do log(1, "  problem: %s", b.text) end
  for _, w in ipairs(S.checks.warnings) do log(1, "  warning: %s", w.text) end
end

function ExecuteCommand(strCommand, tParams)
  tParams = tParams or {}
  if strCommand == "LUA_ACTION" then
    local a = ACTIONS[tParams.ACTION]
    if a then local ok, e = pcall(a, tParams) if not ok then log(1, "%s: %s", tostring(tParams.ACTION), tostring(e)) end end
    return
  end
  -- large request bodies (a floorplan, a picture, a backup) arrive in 4 KB pieces before the request that uses them
  if strCommand == "IO_API_UPLOAD" then
    S.uploads = S.uploads or {}
    for k, u in pairs(S.uploads) do if now() - u.t > 600 then S.uploads[k] = nil end end
    local id = tostring(tParams.ID or "")
    local u = S.uploads[id] or { t = now(), parts = {} }
    u.parts[tonumber(tParams.OFFSET) or 0] = tostring(tParams.DATA or "")
    S.uploads[id] = u
    return
  end
  if strCommand == "IO_API" or strCommand == "IO_API_PART" then
    S.pagelink = S.pagelink or PL.new()
    local nav = false
    if tParams.DATA then
      local d = J.decode(PL.b64dec(tParams.DATA))
      if type(d) ~= "table" then log(2, "Web view request: unreadable DATA") return end
      nav = true
      for _, k in ipairs({ "ID", "METHOD", "PATH", "BODY", "SIZE", "OFFSET", "VIEW", "BTN" }) do tParams[k] = d[k] ~= nil and tostring(d[k]) or nil end
      tParams.UPLOAD = nil
    end
    local piece
    if strCommand == "IO_API" then
      local body, reply = tParams.BODY, nil
      if tParams.UPLOAD and tParams.UPLOAD ~= "" then
        local u = (S.uploads or {})[tostring(tParams.UPLOAD)]
        local total, parts, off = tonumber(tParams.TOTAL) or 0, {}, 0
        while u and off < total do
          local part = u.parts[off]
          if not part or part == "" then break end
          parts[#parts + 1] = part; off = off + #part
        end
        if off >= total and u then body = table.concat(parts)
        else reply = J.encode({ status = 409, data = { error = "Upload incomplete", resend_from = off } }) end
      end
      -- the button the request came through (a companion button relays its page's requests with REPLY_TO)
      S.nav_from = nav and S.nav_button(tParams) or nil
      if nav then log(4, "Page request %s %s from %s", tostring(tParams.METHOD), tostring(tParams.PATH), S.nav_from and ("button " .. S.nav_from) or "this driver's own button") end
      if not reply then reply = nav and S.nav_request(tParams.METHOD, tParams.PATH, body) or S.ui_request(tParams.METHOD, tParams.PATH, body) end
      S.nav_from = nil
      piece = PL.store(S.pagelink, tParams.ID or "0", reply, now(), tParams.SIZE)
    else
      piece = PL.piece(S.pagelink, tParams.ID, tParams.OFFSET, tParams.SIZE) or string.format("%s|0|0|0|", tostring(tParams.ID))
    end
    if tParams.REPLY_TO and tonumber(tParams.REPLY_TO) then
      IO.send_to_device(tParams.REPLY_TO, "IO_API_REPLY", nav and { PIECE64 = PL.b64enc(piece) } or { SLOT = tostring(tParams.SLOT or ""), PIECE = piece })
    elseif nav then
      IO.send_data_to_ui("IO_API_REPLY", { PIECE = PL.b64enc(piece) })
    else
      IO.set_var(PL.var_for(tParams.SLOT), piece)
    end
    return
  end
  -- programming commands (driver.xml <commands>)
  if strCommand == "SET_MODE" then
    local ok, err = set_mode(tostring(tParams.Mode or tParams.MODE or ""), "programming")
    if not ok then log(1, "Set Mode: %s", err) end
    return
  end
  if strCommand == "FORGET_ROOM_LEARNING" then
    local want = tostring(tParams.Room or tParams.ROOM or ""):lower()
    for _, r in ipairs(S.fp.rooms) do if r.name:lower() == want then S.forget(r.id); log(3, "Forgot what was learned for %s", r.name) return end end
    log(1, "Forget Room Learning: no room called %s", want)
    return
  end
  if strCommand == "FORGET_ALL_LEARNING" then
    if tostring(tParams.Confirm or tParams.CONFIRM or "") ~= "FORGET" then log(1, "Forget All Learning: set Confirm to FORGET") return end
    S.forget(nil); log(3, "Forgot everything learned")
    return
  end
  if strCommand == "RELEARN_FROM_HISTORY" then S.relearn() return end
  -- the whole-home pause (Minutes: empty or 0 = until resumed)
  if strCommand == "PAUSE_AUTOMATION" then S.pause(tParams.Minutes or tParams.MINUTES, "programming") return end
  if strCommand == "RESUME_AUTOMATION" then S.resume("programming") return end
  if strCommand == "TOGGLE_PAUSE" then if S.paused() then S.resume("programming") else S.pause(tParams.Minutes or tParams.MINUTES, "programming") end return end
  -- automatic control on / off
  if strCommand == "ENABLE_CONTROL" then S.control_set(true, "home", "programming") return end
  if strCommand == "DISABLE_CONTROL" then S.control_set(false, "home", "programming") return end
  if strCommand == "TOGGLE_CONTROL" then S.control_toggle("home", "programming") return end
  if strCommand == "ENABLE_ROOM_CONTROL" or strCommand == "DISABLE_ROOM_CONTROL" or strCommand == "TOGGLE_ROOM_CONTROL" then
    local id = S.room_param(tParams)
    if not id then log(1, "%s: no room called %s", strCommand, tostring(tParams.Room or tParams.ROOM)) return end
    if strCommand == "TOGGLE_ROOM_CONTROL" then S.control_toggle({ id }, "programming")
    else S.control_set(strCommand == "ENABLE_ROOM_CONTROL", { id }, "programming") end
    return
  end
  -- the companion Navigator button driver registering
  if strCommand == "IO_REGISTER_VIEW" then S.register_view(tParams.DEVICE_ID, tParams.ROOM, tParams.THEME, tParams) return end
  -- the Control button pressed: toggle its room (or the whole home). A plain button can't ask for the Touchscreen
  -- PIN, so only the Touchscreen Control property applies.
  if strCommand == "IO_CONTROL_TOGGLE" then
    local from = tonumber(tParams.DEVICE_ID)
    if IO.prop("Touchscreen Control") == "Not allowed" then
      log(2, "Control button %s pressed: touchscreen changes are switched off (Touchscreen Control)", tostring(from))
      if from and S.ctl_views[from] then IO.send_to_device(from, "IO_VIEW_STATE", { ICON = S.ctl_views[from].icon or "enabled" }) end
      return
    end
    local room = tostring(tParams.ROOM or "")
    if room:sub(1, 1) == "?" then log(2, "Control button %s: no room called %s; switching the whole home", tostring(from), room:sub(2)) end
    local known = false
    for _, r in ipairs(S.fp.rooms) do if r.id == room then known = true end end
    if room ~= "" and known then S.control_toggle({ room }, "touchscreen") else S.control_toggle("home", "touchscreen") end
    return
  end
  -- a keypad button on one of a Control button's Enable / Disable / Toggle connections (0.4.7): as the main
  -- driver's own keypad connections, so Touchscreen Control doesn't apply
  if strCommand == "IO_CONTROL_KEYPAD" then
    local room = tostring(tParams.ROOM or "")
    local known = false
    for _, r in ipairs(S.fp.rooms) do if r.id == room then known = true end end
    local tg = (room ~= "" and known) and { room } or "home"
    local kind = tostring(tParams.KIND or "")
    if kind == "enable" then S.control_set(true, tg, "keypad")
    elseif kind == "disable" then S.control_set(false, tg, "keypad")
    elseif kind == "toggle" then S.control_toggle(tg, "keypad") end
    return
  end
  log(4, "Unknown command %s", tostring(strCommand))
end

-- Conditionals: Mode is (LIST), Home is occupied (BOOL), Learning progress (NUMBER)
local LOGIC = { EQUAL = "=", NOT_EQUAL = "!=", LESS_THAN = "<", LESS_THAN_OR_EQUAL = "<=", GREATER_THAN = ">", GREATER_THAN_OR_EQUAL = ">=" }
function TestCondition(strConditionName, tParams)
  tParams = tParams or {}
  local function bool(v) if tParams.VALUE == "False" or tParams.VALUE == false then return not v end return v end
  if strConditionName == "MODE_IS" then
    local same = tostring(tParams.VALUE or "") == S.settings.mode
    if (LOGIC[tParams.LOGIC or ""] or "=") == "!=" then return not same end
    return same
  end
  if strConditionName == "CONTROL_ENABLED" then return bool(S.settings.control.enabled ~= false) end
  if strConditionName == "AUTOMATION_PAUSED" then return bool(S.paused()) end
  if strConditionName == "HOME_OCCUPIED" then return bool(L.tracker ~= nil and #TR.occupied_rooms(L.tracker) > 0 and recording()) end
  if strConditionName == "LEARNING_PROGRESS" or strConditionName == "PREDICTION_SCORE" then
    local a
    if strConditionName == "PREDICTION_SCORE" then local sc = SH.score(stats(), now(), 7).totals.score; a = sc and math.floor(sc * 100 + 0.5) or 0
    else a = math.floor(MD.progress(L.model).home * 100 + 0.5) end
    local b = tonumber(tParams.VALUE) or 0
    local op = LOGIC[tParams.LOGIC or ""] or ">="
    if op == "<" then return a < b elseif op == "<=" then return a <= b elseif op == ">" then return a > b
    elseif op == ">=" then return a >= b elseif op == "=" then return a == b end
    return a ~= b
  end
  return false
end

-- the Room list in programming commands (DYNAMIC_LIST parameters)
-- SDK CHECK: Composer calls GetCommandParamList(command, param) and shows the names returned
function GetCommandParamList(strCommand, strParamName)
  local out = {}
  if S.fp then for _, r in ipairs(S.fp.rooms) do out[#out + 1] = r.name end end
  table.sort(out)
  return out
end

-- commands sent to this driver's proxy id arrive here, and keypad buttons on its Button Link connections
function ReceivedFromProxy(idBinding, strCommand, tParams)
  if type(strCommand) == "string" and strCommand:match("^IO_") then ExecuteCommand(strCommand, tParams or {}) return end
  if S.keypad and tonumber(idBinding) ~= 5001 and S.keypad(idBinding, strCommand) then return end
end

--------------------------------------------------------------------------------
-- Properties and lifecycle
--------------------------------------------------------------------------------
function OnPropertyChanged(strProperty)
  if not S.settings then return end
  if strProperty == "Debug Level" then
    local v = IO.prop("Debug Level")
    if DEBUG_LEVELS[v] and v ~= S.settings.debug then S.settings.debug = v; S.settings_unreadable = nil; save_settings() end
    apply_debug()
  elseif strProperty == "Lights" or strProperty == "Motion Sensors" or strProperty == "Contact Sensors" then
    S.discover()
  elseif strProperty == "Mode" then
    local v = IO.prop("Mode")
    if v ~= S.settings.mode then
      local ok, err = set_mode(v, "composer")
      if not ok then log(1, "Mode: %s", err); IO.update_prop("Mode", S.settings.mode); IO.update_prop("Status", "Mode not changed: " .. err) end
    end
  elseif strProperty == "Turn Off Empty Rooms" or strProperty == "Path Lights on Switches" then
    for _, x in ipairs(AUTO_YESNO) do
      if x[1] == strProperty then
        local v = IO.prop(x[1]) == "Yes"
        if v ~= (S.settings.auto[x[2]] == true) then S.settings.auto[x[2]] = v; S.settings_unreadable = nil; save_settings() end
      end
    end
  elseif strProperty == "Prediction Confidence (%)" or strProperty == "Path Level (Evening)" or strProperty == "Path Level (Night)"
    or strProperty == "Path Level (Day)" or strProperty == "Path Timeout (s)" or strProperty == "Ramp Time (s)"
    or strProperty == "Warning Time (s)" or strProperty == "Hold Time (min)" or strProperty == "Manual Off Delay (s)" then
    for _, x in ipairs(AUTO_PROPS) do
      local v = tonumber(IO.prop(x[1]) or "")
      if x[1] == strProperty and v and v >= x[3] and v <= x[4] and v ~= S.settings.auto[x[2]] then S.settings.auto[x[2]] = v; S.settings_unreadable = nil; save_settings() end
    end
  elseif strProperty == "Enabled LED Color" or strProperty == "Disabled LED Color" or strProperty == "Whole Home Off LED Color" or strProperty == "Button Off LED Color" then
    S.control_leds_changed()
  elseif strProperty == "Learning Fade (days)" then
    local v = tonumber(IO.prop("Learning Fade (days)"))
    if v and v >= 7 and v <= 120 and v ~= S.settings.learn.fade_days then S.settings.learn.fade_days = v; S.settings_unreadable = nil; save_settings() end
  end
end

function OnDriverLateInit()
  S.dev = DV.new()
  -- hidden reply variables for the Composer tabs (one per open page)
  IO.add_var(PL.VAR, "", "STRING", true)
  for i = 1, PL.SLOTS do IO.add_var(PL.var_for(i), "", "STRING", true) end
  load_settings()
  apply_debug()
  load_floorplan()
  load_model()
  load_feedback()
  L.log, L.rec = LG.new(), RC.new()
  pcall(LG.resume, L.log, now())   -- the Insights page's latest events and today's count, back after a restart
  for _, v in ipairs(VARS) do IO.add_var(v[1], v[2] == "BOOL" and "0" or "", v[2]) end
  S.discover()
  S.av = { rooms = {}, links = {}, watching = {}, raw = {}, live = {} }
  S.av_discover()
  check_new_devices()
  sync_rooms()
  S.find_agents()
  sync_scene_events()
  S.control_boot()
  S.sweep_room_vars()
  IO.update_prop("Driver Version", DRIVER_VERSION)
  -- the mode as saved (a Mode property changed while the driver was off counts too)
  local mode = S.settings.mode
  S.settings.mode = "Setup"
  local pm = IO.prop("Mode")
  set_mode(MODES[pm] and pm ~= "Setup" and pm or mode, "boot")
  if S.settings.mode == "Setup" then
    IO.update_prop("Mode", "Setup"); IO.set_var("MODE", "Setup")
    IO.update_prop("Status", "Setup: draw the home and place lights and sensors on the Setup tab")
  end
  IO.update_prop("Learning Fade (days)", tostring(S.settings.learn.fade_days))
  for _, x in ipairs(AUTO_PROPS) do IO.update_prop(x[1], tostring(S.settings.auto[x[2]])) end
  for _, x in ipairs(AUTO_YESNO) do IO.update_prop(x[1], S.settings.auto[x[2]] and "Yes" or "No") end
  publish_pause()
  S.learn_timer = IO.timer(15000, learn_tick, true)
  -- listeners can miss a change: read everything again every 5 minutes; look for new devices every 30
  S.reread_timer = IO.timer(300000, function() DV.reread(S.dev, now(), inverted()); S.av_reread() end, true)
  S.discover_timer = IO.timer(1800000, function() S.discover(); S.av_discover(); check_new_devices() end, true)
  log(3, "Intelligent Occupancy %s started", DRIVER_VERSION)
end

function OnDriverDestroyed()
  IO.cancel(S.reread_timer); IO.cancel(S.discover_timer); IO.cancel(S.learn_timer); IO.cancel(S.ctl_timer)
  if L.rec then pcall(S.tag_lights, true) end
  if L.log then pcall(LG.flush, L.log) end
  if L.model_dirty then pcall(save_model) end
  if S.fb_dirty then pcall(save_feedback) end
  for _, d in ipairs((S.dev and S.dev.list) or {}) do for _, vid in pairs(d.vars or {}) do IO.unlisten(d.id, vid) end end
  for id, ids in pairs((S.av and S.av.watching) or {}) do for _, vid in pairs(ids) do IO.unlisten(id, vid) end end
end

-- exported for tests
S._internal = { api_request = api_request, update_checks = update_checks, learn_tick = learn_tick, set_mode = set_mode, insights = insights }
