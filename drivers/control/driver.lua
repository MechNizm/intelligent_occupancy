--[[
  Intelligent Occupancy Control - Control4 DriverWorks driver (companion Navigator button)
  Copyright 2026 MechNizm Creative Studios

  A button for touchscreens and the app that opens the main driver's Control page: automatic control on and off
  for the whole home and each room. Its icon shows the state: enabled, disabled, partial (some rooms off), or
  offline (the main driver isn't answering). Show picks the whole home or one room.

  How it works (CLAUDE.md 4):
    - Main Driver (a device selector) is the Intelligent Occupancy driver. This driver sends it
      IO_REGISTER_VIEW { DEVICE_ID, ROOM, THEME }; the main driver answers IO_VIEW_INFO { WEB_URL, ICON, ROOMS }
      and later IO_VIEW_STATE { ICON } when the icon changes. Registered again every 10 minutes; no answer
      within 30 s shows the offline icon.
    - The web view's page (controller://driver/intelligent_occupancy/control.html) sends its requests with
      C4.sendCommand("IO_API", { DATA }), which arrive here (ReceivedFromProxy on 5001). They are passed to the
      main driver with REPLY_TO, and its replies (IO_API_REPLY { PIECE64 }) go back to the page with
      SendDataToUI("IO_API_REPLY", { PIECE }).
    - The last page address is kept in persist, so the button works straight after a reboot.
]]
DRIVER_VERSION = "0.3.23"
-- One source, two drivers (the build stamps this line): "control" = Intelligent Occupancy Control (automatic
-- control switches), "plan" = Intelligent Occupancy Floorplan (the locked floorplan: lights and room AV by touch)
VIEW_KIND = "control"
local BINDING = 5001
local timers = {}

local function has(fn) return C4 and type(C4[fn]) == "function" end
local function prop(n) return Properties and Properties[n] or "" end
local function update(n, v) if has("UpdateProperty") and Properties[n] ~= v then C4:UpdateProperty(n, v) end end
local function log(fmt, ...) if prop("Debug Level") == "Debug" then print(string.format(fmt, ...)) end end
local function persist_get(k) return has("PersistGetValue") and C4:PersistGetValue(k) or nil end
local function persist_set(k, v) if has("PersistSetValue") and persist_get(k) ~= v then C4:PersistSetValue(k, v) end end
local function cancel(name) if timers[name] and timers[name].Cancel then pcall(function() timers[name]:Cancel() end) end timers[name] = nil end
local function timer(name, ms, fn, rep)
  cancel(name)
  if has("SetTimer") then timers[name] = C4:SetTimer(ms, function() fn() end, rep or false) end
end

local S = { icon = nil, rooms = {}, url = nil }
CONTROL = S   -- (tests)

local function main_id() return tonumber(prop("Main Driver")) end

local function set_icon(icon)
  if VIEW_KIND == "plan" and icon ~= "offline" then icon = "plan" end   -- the floorplan button has one picture (and offline)
  if icon == S.icon then return end   -- only when it changes (CLAUDE.md 6)
  S.icon = icon
  if has("SendToProxy") then C4:SendToProxy(BINDING, "ICON_CHANGED", { icon = icon }) end
  local label = { enabled = "On", disabled = "Off", partial = "On (some rooms off)", plan = "Connected", offline = "The Intelligent Occupancy driver isn't answering" }
  update("Status", label[icon] or icon)
end

-- the web view's address, sent now and again 3 s later (the proxy isn't ready straight away)
local function set_url(url)
  if not url or url == "" then return end
  S.url = url
  persist_set("url", url)
  local function send() if has("SendToProxy") then C4:SendToProxy(BINDING, "URL_CHANGED", { url = url }) end end
  send()
  timer("url", 3000, send)
end

--- which room this button shows: the Show property's room name -> its id ("" = the whole home)
local function show_room()
  local want = prop("Show")
  for _, r in ipairs(S.rooms) do if r.name == want then return r.id end end
  return ""
end
local function theme() local t = prop("Theme"); return (t == "Light" and "light") or (t == "Dark" and "dark") or "" end
--- the floorplan button: the floor it opens on (Start Floor's name -> id; "" = the first)
local function start_floor()
  local want = prop("Start Floor")
  for _, f in ipairs(S.floors or {}) do if f.name == want then return f.id end end
  return ""
end
local function yes(p) return prop(p) ~= "Not allowed" end

local function register()
  local id = main_id()
  if not id then set_icon("offline"); update("Status", "Choose the Intelligent Occupancy driver in Main Driver"); return end
  S.waiting = true
  if has("SendToDevice") then
    local params = { DEVICE_ID = tostring(C4:GetDeviceID()), ROOM = show_room(), THEME = theme(), KIND = VIEW_KIND }
    if VIEW_KIND == "plan" then
      -- what this button's page may switch (the main driver checks it on every request from this button)
      params.ROOM = ""
      params.FLOOR = start_floor()
      params.LIGHTS = yes("Light Switching") and "1" or "0"
      params.ROOMOFF = yes("Room Off") and "1" or "0"
      params.UNLOCKED = prop("Switching At Start") == "Unlocked" and "1" or "0"
    end
    C4:SendToDevice(id, "IO_REGISTER_VIEW", params)
  end
  timer("answer", 30000, function() if S.waiting then set_icon("offline") end end)
end

-- the main driver's rooms ("id=name|id=name"), for the Show property's list
local function set_rooms(text)
  local rooms, names = {}, { "Whole home" }
  for part in tostring(text or ""):gmatch("[^|]+") do
    local id, name = part:match("^([^=]+)=(.*)$")
    if id then rooms[#rooms + 1] = { id = id, name = name }; names[#names + 1] = name end
  end
  S.rooms = rooms
  local list = table.concat(names, ",")
  if list ~= S.room_list then
    S.room_list = list
    persist_set("rooms", text)
    if has("UpdatePropertyList") then pcall(function() C4:UpdatePropertyList("Show", list, prop("Show") ~= "" and prop("Show") or "Whole home") end) end
  end
end

-- the main driver's floors ("id=name|..."), for the floorplan button's Start Floor list
local function set_floors(text)
  local floors, names = {}, {}
  for part in tostring(text or ""):gmatch("[^|]+") do
    local id, name = part:match("^([^=]+)=(.*)$")
    if id then floors[#floors + 1] = { id = id, name = name }; names[#names + 1] = name end
  end
  S.floors = floors
  local list = table.concat(names, ",")
  if list ~= S.floor_list and #names > 0 then
    S.floor_list = list
    persist_set("floors", text)
    if has("UpdatePropertyList") then pcall(function() C4:UpdatePropertyList("Start Floor", list, prop("Start Floor") ~= "" and prop("Start Floor") or names[1]) end) end
  end
end

function ExecuteCommand(strCommand, tParams)
  tParams = tParams or {}
  if strCommand == "IO_VIEW_INFO" then
    S.waiting = false
    cancel("answer")
    set_rooms(tParams.ROOMS)
    if VIEW_KIND == "plan" then set_floors(tParams.FLOORS) end
    set_url(tParams.WEB_URL)
    set_icon(tParams.ICON or "enabled")
    return
  end
  if strCommand == "IO_VIEW_STATE" then
    S.waiting = false
    set_icon(tParams.ICON or "enabled")
    return
  end
  if strCommand == "IO_API_REPLY" then
    -- a reply for this button's web view
    if has("SendDataToUI") then C4:SendDataToUI("IO_API_REPLY", { PIECE = tParams.PIECE64 or "" }) end
    return
  end
  if strCommand == "LUA_ACTION" and tParams.ACTION == "REGISTER" then register() return end
end

-- the web view's requests (C4.sendCommand) arrive on the button's proxy: pass them to the main driver
function ReceivedFromProxy(idBinding, strCommand, tParams)
  tParams = tParams or {}
  if strCommand == "IO_API" or strCommand == "IO_API_PART" then
    local id = main_id()
    if not id or not has("SendToDevice") then return end
    C4:SendToDevice(id, strCommand, { DATA = tParams.DATA, REPLY_TO = tostring(C4:GetDeviceID()) })
    return
  end
  if strCommand:match("^IO_") then ExecuteCommand(strCommand, tParams) end
end

function OnPropertyChanged(strProperty)
  if strProperty == "Main Driver" or strProperty == "Show" or strProperty == "Theme" or strProperty == "Start Floor"
    or strProperty == "Light Switching" or strProperty == "Room Off" or strProperty == "Switching At Start" then register() end
end

function OnDriverLateInit()
  update("Driver Version", DRIVER_VERSION)
  -- straight after a reboot: the last page and rooms, until the main driver answers
  set_rooms(persist_get("rooms"))
  if VIEW_KIND == "plan" then set_floors(persist_get("floors")) end
  set_url(persist_get("url"))
  register()
  timer("again", 600000, register, true)   -- a restarted main driver relearns its buttons
end

function OnDriverDestroyed() for k in pairs(timers) do cancel(k) end end
