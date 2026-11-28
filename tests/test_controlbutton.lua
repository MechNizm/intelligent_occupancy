-- The companion Navigator button (drivers/control/driver.lua): registers with the main driver, takes its page,
-- rooms and icon, relays its web view's requests and the replies, shows offline when the main driver is silent
local T = require("t")
local X = require("fixtures")
local mock = require("c4mock")
local J = require("lib.json")
local PL = require("lib.pagelink")

X.project(mock)
local St = require("lib.store")
local FP = require("lib.floorplan")
St.save("floorplan", FP.clean(X.plan()), mock.clock - 60)
mock.boot()
-- keep the main driver's entry points: the button driver's own replace the globals
local MAIN = { ExecuteCommand = ExecuteCommand }
local MAIN_ID = 100

-- load the button driver (from where the tests find drivers/main)
local root = package.path:match("^([^;]*)drivers/main/%?%.lua") or ""
local BTN_ID = 700
local real_id = C4.GetDeviceID
C4.GetDeviceID = function() return BTN_ID end
dofile(root .. "drivers/control/driver.lua")
Properties["Main Driver"] = tostring(MAIN_ID); Properties["Show"] = "Whole home"; Properties["Theme"] = "Driver default"
mock.sent_devices, mock.proxy_out = {}, {}
OnDriverLateInit()
local reg = mock.sent_devices[1]
T.eq(reg.id, MAIN_ID, "registers with the main driver"); T.eq(reg.cmd, "IO_REGISTER_VIEW", "IO_REGISTER_VIEW"); T.eq(reg.params.DEVICE_ID, "700", "with its id")

-- the main driver answers (run it as the main driver)
C4.GetDeviceID = real_id
mock.sent_devices = {}
MAIN.ExecuteCommand("IO_REGISTER_VIEW", reg.params)
local info = mock.sent_devices[1]
T.eq(info.cmd, "IO_VIEW_INFO", "main answers")
C4.GetDeviceID = function() return BTN_ID end
ExecuteCommand(info.cmd, info.params)
T.eq(mock.last_proxy(5001, "URL_CHANGED").params.url, "controller://driver/intelligent_occupancy/control.html?view=control", "web view set to the Control page")
T.eq(mock.last_proxy(5001, "ICON_CHANGED").params.icon, "enabled", "icon: on")
T.ok(mock.prop_lists["Show"]:find("Kitchen", 1, true), "Show lists the rooms"); T.eq(Properties["Status"], "On", "status")
T.eq(mock.persist["url"], "controller://driver/intelligent_occupancy/control.html?view=control", "page kept for a reboot")

-- choose one room: registers again, for that room
Properties["Show"] = "Kitchen"
mock.sent_devices = {}
OnPropertyChanged("Show")
T.eq(mock.sent_devices[1].params.ROOM, "kit", "asks for the kitchen")
C4.GetDeviceID = real_id
mock.sent_devices = {}
MAIN.ExecuteCommand("IO_REGISTER_VIEW", { DEVICE_ID = "700", ROOM = "kit" })
info = mock.sent_devices[1]
C4.GetDeviceID = function() return BTN_ID end
ExecuteCommand(info.cmd, info.params)
T.ok(mock.last_proxy(5001, "URL_CHANGED").params.url:find("room=kit", 1, true), "the page for that room")

-- the web view asks for the control state: relayed to the main driver, the reply comes back to the page
local req = PL.b64enc(J.encode({ ID = "9", METHOD = "GET", PATH = "/api/control", SIZE = "4000" }))
mock.sent_devices = {}
ReceivedFromProxy(5001, "IO_API", { DATA = req })
local relay = mock.sent_devices[1]
T.eq(relay.id, MAIN_ID, "relayed to the main driver"); T.eq(relay.params.REPLY_TO, "700", "with REPLY_TO")
C4.GetDeviceID = real_id
mock.sent_devices = {}
MAIN.ExecuteCommand("IO_API", relay.params)
local reply = mock.sent_devices[1]
T.eq(reply.id, 700, "main replies to the button"); T.eq(reply.cmd, "IO_API_REPLY", "IO_API_REPLY")
C4.GetDeviceID = function() return BTN_ID end
mock.dataui = {}
ExecuteCommand(reply.cmd, reply.params)
local piece = PL.b64dec(mock.dataui[1].params.PIECE)
T.ok(piece:match("^9|"), "the page gets its reply piece"); T.ok(piece:find('"enabled":true', 1, true), "with the state")

-- the kitchen is turned off (a keypad): the button hears and changes its icon
C4.GetDeviceID = real_id
mock.sent_devices = {}
S.control_set(false, { "kit" }, "keypad")
local st = mock.sent_devices[1]
T.eq(st.cmd, "IO_VIEW_STATE", "pushed"); T.eq(st.params.ICON, "disabled", "kitchen off")
C4.GetDeviceID = function() return BTN_ID end
ExecuteCommand(st.cmd, st.params)
T.eq(mock.last_proxy(5001, "ICON_CHANGED").params.icon, "disabled", "icon off"); T.eq(Properties["Status"], "Off", "status off")

-- the main driver goes quiet: offline after 30 s
Properties["Main Driver"] = "999"
OnPropertyChanged("Main Driver")
mock.advance(31)
T.eq(mock.last_proxy(5001, "ICON_CHANGED").params.icon, "offline", "offline icon")
C4.GetDeviceID = real_id
return T.n
