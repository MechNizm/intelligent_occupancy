--[[
  Intelligent Occupancy Control - Control4 DriverWorks driver (companion Navigator button)
  Copyright 2026 MechNizm Creative Studios

  Two drivers from this one file (VIEW_KIND, stamped by the build):
    control - Intelligent Occupancy Control: a plain toggle button, no page. A press turns automatic control on
              or off for the room in its Show property (or the whole home). Its icon shows the state: enabled,
              disabled, partial (whole home: some rooms off) or offline (the main driver isn't answering).
    plan    - Intelligent Occupancy Floorplan: opens the locked floorplan page (a web view of the main driver's
              setup.html?view=plan).
    feedback - Intelligent Occupancy Feedback (0.5.0): opens the Feedback page (feedback.html?view=feedback):
              Auto mode's recent actions, to score. Its icon has a dot while there are actions from the last day
              not scored yet (feedback_new).

  How it works (CLAUDE.md 4, and the Energy Dashboard View driver, which works on a controller):
    - Main Driver (a device selector) is the Intelligent Occupancy driver. This driver sends it IO_REGISTER_VIEW;
      the main driver answers IO_VIEW_INFO { DEVICE_ID, WEB_URL, ICON, ROOMS, FLOORS } and later IO_VIEW_STATE
      { ICON }. Its DEVICE_ID is used from then on (the selector may hold its proxy id). Until it answers, this
      asks again 5, 15, 30, 60, 120 and 300 s later (an update restarts the drivers one after another, so the
      first can be lost), then every 10 minutes; no answer within 30 s shows the offline icon.
    - The floorplan page sends its requests with C4.sendCommand("IO_API", { DATA }). They can arrive in
      ExecuteCommand or in ReceivedFromProxy: both pass them, whole, to the main driver with REPLY_TO, and its
      replies (IO_API_REPLY { PIECE64 }) go back to the page with SendDataToUI("IO_API_REPLY", { PIECE }).
    - The last page address and rooms are kept in persist, so the button works straight after a reboot.
    - The Control button (0.4.7): Icon Style picks the pictures (Glass switch: states enabled, disabled, partial,
      offline; Ring: the same with ring_ in front). Its keypad connections Enable / Disable / Toggle automatic
      control (Button Link, 300 to 302) switch its room or the whole home through the main driver
      (IO_CONTROL_KEYPAD { ROOM, KIND }); their LEDs follow the main driver's LED colours, which come with the
      state (IO_VIEW_INFO / IO_VIEW_STATE { ICON, WHY, LEDS }).
]]
DRIVER_VERSION = "0.6.18"
-- One source, two drivers (the build stamps this line): "control" = Intelligent Occupancy Control (automatic
-- control switches), "plan" = Intelligent Occupancy Floorplan (the locked floorplan: lights and room AV by touch)
VIEW_KIND = "control"
local BINDING = 5001
local KEYPAD = { [300] = "enable", [301] = "disable", [302] = "toggle" }   -- keypad Button Link connections (0.4.7)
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

local S = { icon = nil, rooms = {}, url = nil, led_sent = {} }
CONTROL = S   -- (tests)

-- the selector may hold the main driver's proxy id; once it answers, the device id it reports is used
local function chosen_id() local m = tonumber(prop("Main Driver")); if m and m > 0 then return m end return nil end
local function main_id() if not chosen_id() then return nil end return S.main or chosen_id() end

local status_text   -- (below: what Status says, which needs the rooms)
local function set_icon(icon)
  if VIEW_KIND == "plan" and icon ~= "offline" then icon = "plan" end   -- the floorplan button has one picture (and offline)
  if VIEW_KIND == "feedback" and icon ~= "offline" and icon ~= "feedback_new" then icon = "feedback" end
  if icon == S.icon then return end   -- only when it changes (CLAUDE.md 6)
  S.icon = icon
  -- the Control button's Icon Style: Ring pictures are the same states with ring_ in front
  local shown = (VIEW_KIND == "control" and prop("Icon Style") == "Ring") and ("ring_" .. icon) or icon
  if has("SendToProxy") then C4:SendToProxy(BINDING, "ICON_CHANGED", { icon = shown }) end
  local label = { enabled = "On", disabled = "Off", partial = "On (some rooms off)", plan = "Connected", feedback = "Connected",
    feedback_new = "Connected; actions from the last day to score", offline = "The Intelligent Occupancy driver isn't answering" }
  S.label = label[icon] or icon
  update("Status", icon == "offline" and S.label or status_text(S.label))
end

-- the web view's address, sent now and again 3 s later (the proxy isn't ready straight away)
local function set_url(url)
  if VIEW_KIND == "control" then return end   -- the Control button opens no page
  if not url or url == "" then return end
  S.url = url
  persist_set("url", url)
  local function send() if has("SendToProxy") then C4:SendToProxy(BINDING, "URL_CHANGED", { url = url }) end end
  send()
  timer("url", 3000, send)
end

--- which room this button shows: the Show property's room name -> its id ("" = the whole home)
local function show_room()
  -- Room Name (typed) wins over Show (the list), in case Composer doesn't show the list's rooms
  local typed = prop("Room Name"):lower():gsub("^%s+", ""):gsub("%s+$", "")
  if typed ~= "" then
    for _, r in ipairs(S.rooms) do if r.name:lower() == typed then return r.id end end
    return "?" .. typed   -- not one of the main driver's rooms (yet): the main driver says so
  end
  local want = prop("Show")
  for _, r in ipairs(S.rooms) do if r.name == want then return r.id end end
  return ""
end
-- what Status says once connected: the state, and what this button switches
status_text = function(label)
  if VIEW_KIND ~= "control" then return label end
  local room = show_room()
  local name = "the whole home"
  for _, r in ipairs(S.rooms) do if r.id == room then name = r.name end end
  if room:sub(1, 1) == "?" then return "No room called " .. room:sub(2) .. " (Room Name): switching the whole home" end
  return string.format("%s: %s (%d rooms in Show%s)", name, label, #S.rooms, S.list_error and ("; the list couldn't be filled: " .. S.list_error) or "")
end
local function theme() local t = prop("Theme"); return (t == "Light" and "light") or (t == "Dark" and "dark") or "" end
--- the floorplan button: the floor it opens on (Start Floor's name -> id; "" = the first)
local function start_floor()
  local want = prop("Start Floor")
  for _, f in ipairs(S.floors or {}) do if f.name == want then return f.id end end
  return ""
end
local function yes(p) return prop(p) ~= "Not allowed" end

-- the keypad connections' LEDs, as the main driver's own (lib/control.lua C.led): Enable lit while on, Disable
-- lit while off, Toggle the enabled colour while on and the disabled one (or the whole-home-off one) while off
local LED_DEFAULT = { "00c800", "c80000", "c87800", "000000" }
local function leds()
  local l = {}
  for h in tostring(S.leds or ""):gmatch("[^,]+") do l[#l + 1] = h end
  if #l ~= 4 then l = LED_DEFAULT end
  return { enabled = l[1], disabled = l[2], home_off = l[3], off = l[4] }
end
local function led(kind, on, why)
  local l = leds()
  if kind == "enable" then return { on = l.enabled, off = l.off, state = on and "1" or "0" } end
  if kind == "disable" then return { on = l.disabled, off = l.off, state = on and "0" or "1" } end
  return { on = l.enabled, off = why == "home" and l.home_off or l.disabled, state = on and "1" or "0" }
end
--- send the LEDs that changed (force: all of them again; only: just that connection)
local function send_leds(force, only)
  if VIEW_KIND ~= "control" or not has("SendToProxy") then return end
  if not S.state then return end   -- (not known yet: the main driver hasn't answered)
  local on = S.state ~= "disabled"
  for b, kind in pairs(KEYPAD) do
    if not only or only == b then
      local x = led(kind, on, S.why)
      local was = S.led_sent[b] or {}
      local colors = x.on .. "/" .. x.off
      if force or was.colors ~= colors then
        C4:SendToProxy(b, "BUTTON_COLORS", { ON_COLOR = { COLOR_STR = x.on }, OFF_COLOR = { COLOR_STR = x.off } }, "NOTIFY")
      end
      if force or was.state ~= x.state then C4:SendToProxy(b, "MATCH_LED_STATE", { STATE = x.state }) end
      S.led_sent[b] = { colors = colors, state = x.state }
    end
  end
end
--- the state from the main driver: the icon, and for the LEDs why it's off and their colours
local function set_state(p)
  local icon = p.ICON or "enabled"
  set_icon(icon)
  if VIEW_KIND ~= "control" then return end
  S.state = icon
  if p.WHY then S.why = p.WHY end
  if p.LEDS and p.LEDS ~= "" then S.leds = p.LEDS end
  send_leds(false)
end

local function register()
  S.main = nil
  local id = chosen_id()
  if not id then set_icon("offline"); update("Status", "Choose the Intelligent Occupancy driver in Main Driver"); return end
  S.waiting = true
  S.reg_gen = (S.reg_gen or 0) + 1
  local gen = S.reg_gen
  local function send()
    local params = { DEVICE_ID = tostring(C4:GetDeviceID()), ROOM = show_room(), THEME = theme(), KIND = VIEW_KIND }
    if VIEW_KIND == "plan" then
      -- what this button's page may switch (the main driver checks it on every request from this button)
      params.ROOM = ""
      params.FLOOR = start_floor()
      params.LIGHTS = yes("Light Switching") and "1" or "0"
      params.ROOMOFF = yes("Room Off") and "1" or "0"
      params.CONTROL = yes("Room Control") and "1" or "0"
      params.UNLOCKED = prop("Switching At Start") == "Unlocked" and "1" or "0"
    end
    C4:SendToDevice(id, "IO_REGISTER_VIEW", params)
  end
  if not has("SendToDevice") then return end
  send()
  -- not answered yet: ask again 5, 15, 30, 60, 120 and 300 s later
  local waits = { 5, 15, 30, 60, 120, 300 }
  local function again(i)
    if not waits[i] then return end
    timer("again" .. i, waits[i] * 1000, function()
      if not S.waiting or gen ~= S.reg_gen then return end
      log("no answer from the main driver yet: registering again")
      send(); again(i + 1)
    end)
  end
  again(1)
  timer("answer", 30000, function() if S.waiting then set_icon("offline") end end)
end

-- base64 (plain arithmetic, for the controller's Lua 5.1), to answer the page itself when it can't be passed on
local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local DEC = {}
for i = 1, 64 do DEC[B64:byte(i)] = i - 1 end
local function b64enc(x)
  local out = {}
  for i = 1, #x, 3 do
    local a, b, c = x:byte(i, i + 2)
    local v = a * 65536 + (b or 0) * 256 + (c or 0)
    local c1, c2, c3, c4 = math.floor(v / 262144) % 64, math.floor(v / 4096) % 64, math.floor(v / 64) % 64, v % 64
    out[#out + 1] = B64:sub(c1 + 1, c1 + 1) .. B64:sub(c2 + 1, c2 + 1) .. (b and B64:sub(c3 + 1, c3 + 1) or "=") .. (c and B64:sub(c4 + 1, c4 + 1) or "=")
  end
  return table.concat(out)
end
local function b64dec(x)
  x = tostring(x or ""):gsub("[^%w%+/]", "")
  local out = {}
  for i = 1, #x, 4 do
    local v, k = 0, 0
    for j = i, i + 3 do local d = DEC[x:byte(j) or -1]; if d then v = v * 64 + d; k = k + 1 else v = v * 64 end end
    if k >= 2 then out[#out + 1] = string.char(math.floor(v / 65536) % 256) end
    if k >= 3 then out[#out + 1] = string.char(math.floor(v / 256) % 256) end
    if k >= 4 then out[#out + 1] = string.char(v % 256) end
  end
  return table.concat(out)
end
-- the page's request id, from its DATA ({"ID":"...", ...} in base64)
local function request_id(p)
  local j = b64dec(p and p.DATA or "")
  return j:match('"ID"%s*:%s*"([^"]*)"') or j:match('"ID"%s*:%s*(%d+)')
end
-- answer the page from here: an error it shows (the same piece format as the main driver's replies)
local function answer_page(p, status, msg)
  local id = request_id(p)
  if not id or not has("SendDataToUI") then return end
  local body = string.format('{"status":%d,"data":{"error":"%s"}}', status, msg:gsub('"', "'"))
  C4:SendDataToUI("IO_API_REPLY", { PIECE = b64enc(string.format("%s|0|%d|%d|%s", id, #body, #body, body)) })
end

-- what the page's requests are doing, for the Page Requests property (written at most every 10 s)
local function note_requests(text)
  S.req_text = text
  if S.req_timer then return end
  update("Page Requests", text)
  S.req_timer = true
  timer("reqnote", 10000, function() S.req_timer = nil; if S.req_text ~= Properties["Page Requests"] then update("Page Requests", S.req_text) end end)
end

-- a request from the floorplan page: passed on whole, with REPLY_TO. When it can't be, the page is told why.
local function relay(cmd, p)
  local id = main_id()
  S.asked = (S.asked or 0) + 1
  if not id then
    answer_page(p, 503, "Choose the Intelligent Occupancy driver in this button's Main Driver property (Composer).")
    note_requests(string.format("%d received, none passed on: Main Driver isn't set", S.asked))
    return
  end
  if not has("SendToDevice") then return end
  local fwd = {}
  for k, v in pairs(p or {}) do fwd[k] = v end
  fwd.REPLY_TO = tostring(C4:GetDeviceID())
  -- what this button is and may do, with every request, so the main driver knows even if registering was lost
  fwd.KIND = VIEW_KIND
  if VIEW_KIND == "plan" then
    fwd.LIGHTS = yes("Light Switching") and "1" or "0"
    fwd.ROOMOFF = yes("Room Off") and "1" or "0"
    fwd.CONTROL = yes("Room Control") and "1" or "0"
    fwd.UNLOCKED = prop("Switching At Start") == "Unlocked" and "1" or "0"
    fwd.FLOOR = start_floor()
  end
  C4:SendToDevice(id, cmd, fwd)
  log("relayed %s to %d", cmd, id)
  note_requests(string.format("%d received and passed on to device %d, %d answered%s", S.asked, id, S.answered or 0,
    S.waiting and " (the Intelligent Occupancy driver hasn't answered this button yet)" or ""))
end

-- the Control button pressed: toggle its room (or the whole home); the main driver sends the new icon back
local function press()
  local id = main_id()
  if not id or not has("SendToDevice") then set_icon("offline"); return end
  if S.pressing then return end   -- one press, not a double tap's two
  S.pressing = true
  timer("press", 700, function() S.pressing = false end)
  C4:SendToDevice(id, "IO_CONTROL_TOGGLE", { DEVICE_ID = tostring(C4:GetDeviceID()), ROOM = show_room() })
end

-- a keypad button on one of the Enable / Disable / Toggle connections: its room (or the whole home), through the
-- main driver
local function keypad(b, cmd)
  if cmd == "REQUEST_BUTTON_COLORS" then send_leds(true, b) return end
  if cmd ~= "DO_CLICK" then return end
  local id = main_id()
  if not id or not has("SendToDevice") then return end
  C4:SendToDevice(id, "IO_CONTROL_KEYPAD", { DEVICE_ID = tostring(C4:GetDeviceID()), ROOM = show_room(), KIND = KEYPAD[b] })
  -- the keypad may have changed its own LED on the press: put it right
  if S.led_sent[b] then S.led_sent[b].state = nil end
  send_leds(false, b)
end

-- Composer forgets a list filled by UpdatePropertyList (it goes back to driver.xml's "Whole home" when the project
-- is reloaded), and says nothing when it does: so the lists are filled again at each answer from the main driver
-- and every LIST_REFRESH, not only when the rooms change (0.6.7)
local LIST_REFRESH = 120000
local function fill_lists()
  if not has("UpdatePropertyList") then S.list_error = "this controller has no UpdatePropertyList" return end
  if S.room_list then
    local ok, err = pcall(function() C4:UpdatePropertyList("Show", S.room_list, prop("Show") ~= "" and prop("Show") or "Whole home") end)
    S.list_error = (not ok) and tostring(err) or nil
  end
  if VIEW_KIND == "plan" and S.floor_list and S.floor_list ~= "" then
    local first = S.floor_list:match("^[^,]*")
    pcall(function() C4:UpdatePropertyList("Start Floor", S.floor_list, prop("Start Floor") ~= "" and prop("Start Floor") or first) end)
  end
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
    log("Show list: %s", list)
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
  end
end

function ExecuteCommand(strCommand, tParams)
  tParams = tParams or {}
  if strCommand == "IO_API" or strCommand == "IO_API_PART" then relay(strCommand, tParams) return end
  if strCommand == "IO_VIEW_INFO" then
    S.waiting = false
    cancel("answer")
    S.main = tonumber(tParams.DEVICE_ID) or S.main
    set_rooms(tParams.ROOMS)
    if VIEW_KIND == "plan" then set_floors(tParams.FLOORS) end
    fill_lists()
    set_url(tParams.WEB_URL)
    set_state(tParams)
    if S.label then update("Status", status_text(S.label)) end
    return
  end
  if strCommand == "IO_VIEW_STATE" then
    S.waiting = false
    S.main = S.main or chosen_id()
    set_state(tParams)
    return
  end
  if strCommand == "IO_API_REPLY" then
    S.answered = (S.answered or 0) + 1
    note_requests(string.format("%d received and passed on, %d answered", S.asked or 0, S.answered))
    -- a reply for this button's web view
    if has("SendDataToUI") then C4:SendDataToUI("IO_API_REPLY", { PIECE = tParams.PIECE64 or "" }) end
    return
  end
  if strCommand == "LUA_ACTION" and tParams.ACTION == "REGISTER" then register() return end
  if strCommand == "LUA_ACTION" and tParams.ACTION == "TOGGLE" then press() return end
end

-- the button's proxy: the floorplan page's requests, and (the Control button) a press. Like Control4's Security
-- Light driver, any command on the button that isn't one of ours counts as a press (it sends SELECT).
function ReceivedFromProxy(idBinding, strCommand, tParams)
  tParams = tParams or {}
  strCommand = tostring(strCommand or "")
  if strCommand:match("^IO_") then ExecuteCommand(strCommand, tParams) return end
  log("button: %s", strCommand)
  local b = tonumber(idBinding)
  if VIEW_KIND == "control" and KEYPAD[b] then keypad(b, strCommand) return end
  if VIEW_KIND == "control" and b == BINDING then press() end
end

function OnPropertyChanged(strProperty)
  if strProperty == "Main Driver" or strProperty == "Show" or strProperty == "Room Name" or strProperty == "Theme" or strProperty == "Start Floor"
    or strProperty == "Light Switching" or strProperty == "Room Off" or strProperty == "Room Control" or strProperty == "Switching At Start" then register() end
  if strProperty == "Show" or strProperty == "Room Name" then S.icon = nil end   -- the new room's state comes with the answer
  if strProperty == "Icon Style" and S.icon then local icon = S.icon; S.icon = nil; set_icon(icon) end
end

function OnDriverLateInit()
  update("Driver Version", DRIVER_VERSION)
  -- straight after a reboot: the last page and rooms, until the main driver answers
  set_rooms(persist_get("rooms"))
  if VIEW_KIND == "plan" then set_floors(persist_get("floors")) end
  fill_lists()
  set_url(persist_get("url"))
  register()
  timer("lists", LIST_REFRESH, fill_lists, true)
  timer("again", 600000, register, true)   -- a restarted main driver relearns its buttons
end

function OnDriverDestroyed() for k in pairs(timers) do cancel(k) end end
