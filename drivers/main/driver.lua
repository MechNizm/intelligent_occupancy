--[[
  Intelligent Occupancy - Control4 DriverWorks driver
  Copyright 2026 MechNizm Creative Studios

  Learns how a household moves through the home and lights the way. Phase 1 (this version): the floorplan
  Setup page, finding the project's lights and motion sensors, and showing them live on the plan. Nothing in
  this version sends a command to a light.

  Pages reach the driver through the controller REST API (Composer tabs: IO_API, replies in IO_API_REPLY_1..8)
  or the Navigator bridge (C4.sendCommand IO_API { DATA }, replies through SendDataToUI IO_API_REPLY).
]]
DRIVER_VERSION = "0.1.0"

local IO = require("lib.c4io")
local J = require("lib.json")
local PL = require("lib.pagelink")
local HTTP = require("lib.http")
local St = require("lib.store")
local FP = require("lib.floorplan")
local DV = require("lib.devices")

S = S or {}
local floor = math.floor
local function now() return IO.now() end
local function log(lvl, ...) IO.log(lvl, ...) end
local function stamp(t) return os.date("%Y-%m-%d %H:%M", t) end

--------------------------------------------------------------------------------
-- Settings (settings.json + persist "settings"; CLAUDE.md 5)
--------------------------------------------------------------------------------
local DEBUG_LEVELS = { Error = 1, Info = 3, Debug = 4 }
local function default_settings()
  return { debug = "Error", ui = { theme = "" }, setup = { snap = true } }
end

local function save_settings()
  if S.settings_unreadable then return false end   -- never save defaults over settings we couldn't read
  local t = now()
  local ok = St.save("settings", S.settings, t)
  IO.update_prop("Settings Saved", stamp(t) .. (ok and "" or " (project only: file write failed)"))
  return true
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
  for _, d in ipairs(S.fp.devices) do if d.kind == "sensor" and d.invert then m[d.id] = true end end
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
  local lights, sensors, pl, ps = 0, 0, {}, {}
  for _, d in ipairs(S.fp.devices) do if d.kind == "light" then pl[d.id] = true else ps[d.id] = true end end
  local placed_l, placed_s = 0, 0
  for _, d in ipairs(S.dev.list) do
    if d.kind == "light" then lights = lights + 1; if pl[d.id] then placed_l = placed_l + 1 end
    else sensors = sensors + 1; if ps[d.id] then placed_s = placed_s + 1 end end
  end
  IO.update_prop("Devices", string.format("%d lights (%d placed), %d motion sensors (%d placed)", lights, placed_l, sensors, placed_s))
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
  return file_ok
end

--------------------------------------------------------------------------------
-- Devices
--------------------------------------------------------------------------------
local function selected()
  return { light = IO.prop("Lights") or "", sensor = IO.prop("Motion Sensors") or "" }
end

function S.discover()
  DV.discover(S.dev, selected())
  DV.watch(S.dev, now(), inverted())
  log(3, "Found %d lights and motion sensors (%s)", #S.dev.list, S.dev.how)
  update_checks()
end

function OnWatchedVariableChanged(idDevice, idVariable, strValue)
  if not S.dev then return end
  local d = DV.changed(S.dev, idDevice, idVariable, strValue, now(), inverted())
  if d then log(4, "%s (%d) variable %s = %s", d.name, d.id, tostring(idVariable), tostring(strValue)) end
  -- a sensor that reports for the first time can clear a setup check
  if d and d.kind == "sensor" and S.checks and not S.checks.ready then
    local was = S.checks.summary
    update_checks()
    if was ~= S.checks.summary then log(3, "Setup checks: %s", S.checks.summary) end
  end
end

--------------------------------------------------------------------------------
-- Page API
--------------------------------------------------------------------------------
local function device_list()
  local out = J.array({})
  for _, d in ipairs(S.dev.list) do
    out[#out + 1] = { id = d.id, kind = d.kind, name = d.name, room_name = d.room_name or J.null, selected = d.selected == true,
      found = d.found == true, vars = d.vars, vars_by_name = d.vars_by_name == true }
  end
  return out
end

local function live_list()
  local out = {}
  for id, l in pairs(S.dev.live) do
    out[tostring(id)] = { level = l.level, motion = l.motion, raw = l.raw, t = l.t, seen = l.seen == true }
  end
  return out
end

local function issues()
  local out = J.array({})
  if S.fp_unreadable then out[#out + 1] = "The saved floorplan couldn't be read, so this is an empty plan. Saving replaces the saved copies; restoring a backup brings them back." end
  if S.settings_unreadable then out[#out + 1] = "The saved settings couldn't be read, so defaults are in use until you save." end
  return out
end

local function state()
  return { version = DRIVER_VERSION, settings = S.settings, floorplan = S.fp, devices = device_list(), discovery = S.dev.how,
    live = live_list(), live_key = S.dev.key, checks = S.checks, issues = issues(),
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
  return { kind = "intelligent-occupancy-backup", format = 1, version = DRIVER_VERSION, saved_at = now(),
    settings = S.settings, floorplan = S.fp, images = images }
end

local function restore(b)
  if type(b) ~= "table" or b.kind ~= "intelligent-occupancy-backup" then return 400, { error = "That isn't an Intelligent Occupancy backup file." } end
  local fp, err = FP.clean(b.floorplan)
  if not fp then return 400, { error = "The backup's floorplan can't be used: " .. tostring(err) } end
  local s = default_settings()
  St.merge(s, type(b.settings) == "table" and b.settings or {})
  S.settings_unreadable, S.settings = nil, s
  save_settings(); apply_debug()
  save_floorplan(fp)
  local n = 0
  for _, f in ipairs(fp.floors) do
    local img = type(b.images) == "table" and b.images[f.id] or nil
    if valid_image(img) then IO.file_write(image_file(f.id), img); n = n + 1 else IO.file_write(image_file(f.id), "") end
  end
  DV.reread(S.dev, now(), inverted())
  log(3, "Backup restored: %d rooms, %d devices, %d pictures", #fp.rooms, #fp.devices, n)
  return 200, state()
end

local function api_request(method, path, query, body)
  local function decoded()
    local b = J.decode(body or "")
    if type(b) ~= "table" then return nil end
    return b
  end
  if method == "GET" and path == "/api/state" then return 200, state() end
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
      if type(b.setup) == "table" then S.settings.setup.snap = b.setup.snap ~= false end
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
  if method == "POST" and path == "/api/devices/refresh" then
    S.discover()
    return 200, state()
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
  ["GET /api/floorplan/image"] = true }
local function nav_api(method, path, query, body)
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
local ACTIONS = {}
ACTIONS.REFRESH_DEVICES = function() S.discover() end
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
      for _, k in ipairs({ "ID", "METHOD", "PATH", "BODY", "SIZE", "OFFSET" }) do tParams[k] = d[k] ~= nil and tostring(d[k]) or nil end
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
      if not reply then reply = nav and S.nav_request(tParams.METHOD, tParams.PATH, body) or S.ui_request(tParams.METHOD, tParams.PATH, body) end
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
  log(4, "Unknown command %s", tostring(strCommand))
end

-- commands sent to this driver's proxy id arrive here
function ReceivedFromProxy(idBinding, strCommand, tParams)
  if type(strCommand) == "string" and strCommand:match("^IO_") then ExecuteCommand(strCommand, tParams or {}) end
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
  elseif strProperty == "Lights" or strProperty == "Motion Sensors" then
    S.discover()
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
  S.discover()
  IO.update_prop("Driver Version", DRIVER_VERSION)
  IO.update_prop("Status", "Setup: draw the home and place lights and sensors on the Setup tab")
  -- listeners can miss a change: read everything again every 5 minutes; look for new devices every 30
  S.reread_timer = IO.timer(300000, function() DV.reread(S.dev, now(), inverted()) end, true)
  S.discover_timer = IO.timer(1800000, function() S.discover() end, true)
  log(3, "Intelligent Occupancy %s started", DRIVER_VERSION)
end

function OnDriverDestroyed()
  IO.cancel(S.reread_timer); IO.cancel(S.discover_timer)
  for _, d in ipairs((S.dev and S.dev.list) or {}) do for _, vid in pairs(d.vars or {}) do IO.unlisten(d.id, vid) end end
end

-- exported for tests
S._internal = { api_request = api_request, update_checks = update_checks }
