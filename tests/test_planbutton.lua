-- The companion Floorplan button: registers as a "plan" view with what it may switch; its page's requests come
-- through it (REPLY_TO), switch lights (ON / OFF) and turn a room off (ROOM_OFF) only where its properties allow;
-- its view settings are kept per button; this driver's own button and other buttons can't switch
local T = require("t")
local X = require("fixtures")
local mock = require("c4mock")
local J = require("lib.json")
local PL = require("lib.pagelink")

X.project(mock)
mock.add_room(601, "Living Room", { video = 81, audio = { 82 } })
local St = require("lib.store")
local FP = require("lib.floorplan")
St.save("floorplan", FP.clean(X.plan()), mock.clock - 60)
mock.boot()
local MAIN = { ExecuteCommand = ExecuteCommand }

-- the button driver, as the plan kind (what the build makes of it)
local root = package.path:match("^([^;]*)drivers/main/%?%.lua") or ""
local real_id = C4.GetDeviceID
C4.GetDeviceID = function() return 710 end
dofile(root .. "drivers/control/driver.lua")
VIEW_KIND = "plan"   -- (the build stamps this line for the Floorplan driver; the driver reads it as it runs)
Properties["Main Driver"] = "100"; Properties["Light Switching"] = "Allowed"; Properties["Room Off"] = "Not allowed"; Properties["Switching At Start"] = "Unlocked"
mock.sent_devices = {}
OnDriverLateInit()
local reg = mock.sent_devices[1]
T.eq(reg.params.KIND, "plan", "registers as a floorplan button"); T.eq(reg.params.LIGHTS, "1", "may switch lights"); T.eq(reg.params.ROOMOFF, "0", "may not turn rooms off")
C4.GetDeviceID = real_id
mock.sent_devices = {}
MAIN.ExecuteCommand("IO_REGISTER_VIEW", reg.params)
local info = mock.sent_devices[1]
T.ok(info.params.WEB_URL:find("setup.html?view=plan&v=710", 1, true), "its page: the locked plan")
T.ok(info.params.FLOORS:find("f1=Ground", 1, true), "the floors, for Start Floor")
C4.GetDeviceID = function() return 710 end
ExecuteCommand(info.cmd, info.params)
T.eq(mock.last_proxy(5001, "ICON_CHANGED").params.icon, "plan", "its icon")
T.ok(mock.prop_lists["Start Floor"]:find("Ground", 1, true), "Start Floor lists the floors")
C4.GetDeviceID = real_id

-- the page's request reaches the button either way (ExecuteCommand or ReceivedFromProxy): relayed whole to the
-- main driver with REPLY_TO, and the reply goes back to the page
for _, way in ipairs({ "ExecuteCommand", "ReceivedFromProxy" }) do
  C4.GetDeviceID = function() return 710 end
  mock.sent_devices, mock.dataui = {}, {}
  local data = PL.b64enc(J.encode({ ID = "w" .. way, METHOD = "GET", PATH = "/api/view", SIZE = "60000" }))
  if way == "ExecuteCommand" then ExecuteCommand("IO_API", { DATA = data }) else ReceivedFromProxy(5001, "IO_API", { DATA = data }) end
  local relayed = mock.sent_devices[1]
  T.ok(relayed and relayed.id == 100 and relayed.cmd == "IO_API", "relayed to the main driver (" .. way .. ")")
  T.eq(relayed.params.REPLY_TO, "710", "with REPLY_TO (" .. way .. ")"); T.eq(relayed.params.DATA, data, "and the request (" .. way .. ")")
  C4.GetDeviceID = real_id
  mock.sent_devices = {}
  MAIN.ExecuteCommand(relayed.cmd, relayed.params)
  local reply = mock.sent_devices[1]
  C4.GetDeviceID = function() return 710 end
  ExecuteCommand(reply.cmd, reply.params)
  T.ok(PL.b64dec(mock.dataui[1].params.PIECE):find('"kind":"plan"', 1, true), "the page gets its answer (" .. way .. ")")
  C4.GetDeviceID = real_id
end

-- a request from this button's page, as the main driver gets it
local n = 0
local function from(btn, method, path, body)
  n = n + 1
  local data = PL.b64enc(J.encode({ ID = "p" .. n, METHOD = method, PATH = path, BODY = body and J.encode(body) or "", SIZE = "60000" }))
  mock.sent_devices = {}
  MAIN.ExecuteCommand("IO_API", { DATA = data, REPLY_TO = btn and tostring(btn) or nil })
  local piece
  if btn then piece = PL.b64dec(mock.sent_devices[#mock.sent_devices].params.PIECE64)
  else piece = PL.b64dec(mock.dataui[#mock.dataui].params.PIECE) end
  return J.decode(piece:match("^[^|]*|[^|]*|[^|]*|[^|]*|(.*)$"))
end
local v = from(710, "GET", "/api/view")
T.eq(v.data.kind, "plan", "the page learns it's a floorplan button"); T.eq(v.data.lights, true, "lights allowed"); T.eq(v.data.roomoff, false, "room off not")
T.eq(v.data.unlocked, true, "starts unlocked")
-- the kitchen downlights are at 60: a tap turns them off
local sent = #mock.sent_devices
local r = from(710, "POST", "/api/light", { id = 202, on = false })
T.eq(r.status, 200, "light switched")
local cmd
for _, x in ipairs(mock.sent_devices) do if x.id == 202 then cmd = x.cmd end end
T.eq(cmd, "OFF", "OFF sent to the light")
r = from(710, "POST", "/api/light", { id = 201 })
cmd = nil
for _, x in ipairs(mock.sent_devices) do if x.id == 201 then cmd = x.cmd end end
T.eq(cmd, "ON", "a light that's off: ON")
T.eq(from(710, "POST", "/api/light", { id = 301 }).status, 404, "a sensor isn't a light")
-- room off: not allowed from this button
mock.room_av(601, { video = 61 })
T.eq(from(710, "POST", "/api/room/off", { room = "liv" }).status, 403, "Room Off not allowed")
-- allowed after the property changes
Properties["Room Off"] = "Allowed"
C4.GetDeviceID = function() return 710 end
mock.sent_devices = {}
OnPropertyChanged("Room Off")
reg = mock.sent_devices[1]
C4.GetDeviceID = real_id
MAIN.ExecuteCommand("IO_REGISTER_VIEW", reg.params)
r = from(710, "POST", "/api/room/off", { room = "liv" })
T.eq(r.status, 200, "room off allowed now")
local off
for _, x in ipairs(mock.sent_devices) do if x.id == 601 and x.cmd == "ROOM_OFF" then off = true end end
T.ok(off, "ROOM_OFF sent to the Control4 room")
T.eq(from(710, "POST", "/api/room/off", { room = "hall" }).status, 404, "a room with no Control4 room")
-- this driver's own button (no REPLY_TO) and a Control button may look, not switch
T.eq(from(nil, "POST", "/api/light", { id = 202 }).status, 403, "the main button can't switch lights")
MAIN.ExecuteCommand("IO_REGISTER_VIEW", { DEVICE_ID = "720", KIND = "control" })
T.eq(from(720, "POST", "/api/light", { id = 202 }).status, 403, "nor can a Control button")
-- the view settings, kept for this button
r = from(710, "PUT", "/api/view/prefs", { show = { sensors = false, names = true }, picture = true, opacity = 0.3 })
T.eq(r.status, 200, "saved")
v = from(710, "GET", "/api/view")
T.eq(v.data.prefs.show.sensors, false, "sensors hidden"); T.eq(v.data.prefs.opacity, 0.3, "picture opacity")
T.eq(from(nil, "GET", "/api/view").data.prefs, nil, "another view's settings are its own")
-- lights and sensors shown as device and name, device only or name only
r = from(710, "PUT", "/api/view/prefs", { show = { lights = "name", sensors = "device", names = false, doors = "junk" }, picture = true, opacity = 0.3 })
T.eq(r.data.show.lights, "name", "lights by name only"); T.eq(r.data.show.sensors, "device", "sensors without names")
T.eq(r.data.show.names, false, "room names hidden"); T.eq(r.data.show.doors, true, "anything else: shown")
-- each room's automatic control: the name in a pill, or a dot and a caption (0.6.6)
r = from(710, "PUT", "/api/view/prefs", { show = { control = "caption" } })
T.eq(r.data.show.control, "caption", "control as a dot and caption")
r = from(710, "PUT", "/api/view/prefs", { show = { control = "pill" } })
T.eq(r.data.show.control, "pill", "control as a pill")
r = from(710, "PUT", "/api/view/prefs", { show = { control = "badge" } })
T.eq(r.data.show.control, true, "anything else: shown the usual way")
-- the lock as it was left is kept with the view
r = from(710, "PUT", "/api/view/prefs", { show = { lights = "name" }, unlocked = true })
T.eq(from(710, "GET", "/api/view").data.prefs.unlocked, true, "unlocked kept")
r = from(710, "PUT", "/api/view/prefs", { show = { lights = "name" }, unlocked = false })
T.eq(from(710, "GET", "/api/view").data.prefs.unlocked, false, "locked kept")
r = from(710, "PUT", "/api/view/prefs", { show = { lights = "name", sensors = "device", names = false }, picture = true, opacity = 0.3 })
T.eq(from(710, "GET", "/api/view").data.prefs.unlocked, nil, "not given: the button's Switching At Start")

-- the Setup tab's choice is kept in the settings
local btn_exec = ExecuteCommand
ExecuteCommand = MAIN.ExecuteCommand   -- (mock.api calls the global; the button driver's replaced it)
local st2, sv = mock.api("PUT", "/api/settings", { setup = { show = { sensors = "device", lights = false } } })
ExecuteCommand = btn_exec
T.eq(sv.setup.show.sensors, "device", "Setup tab: sensors without names"); T.eq(sv.setup.show.lights, false, "lights hidden")
T.eq(S.settings.setup.snap, true, "other setup settings untouched")
-- after a restart the button is remembered with what it may do
mock.clock = mock.clock + 60
mock.boot()
MAIN.ExecuteCommand = ExecuteCommand
T.eq(from(710, "POST", "/api/light", { id = 202, on = true }).status, 200, "still allowed after a restart")
T.eq(from(710, "GET", "/api/view").data.prefs.opacity, 0.3, "settings kept")
T.eq(S.settings.setup.show.sensors, "device", "the Setup tab's choice kept after a restart")
return T.n
