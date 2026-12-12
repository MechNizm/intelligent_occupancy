-- The companion Control button (drivers/control/driver.lua, the control kind): a plain toggle button. It registers
-- with the main driver (again if the first is lost), shows the state of its room (or the whole home) as its icon,
-- opens no page, and a press toggles its room; Touchscreen Control can switch presses off
local T = require("t")
local X = require("fixtures")
local mock = require("c4mock")

X.project(mock)
local St = require("lib.store")
local FP = require("lib.floorplan")
St.save("floorplan", FP.clean(X.plan()), mock.clock - 60)
mock.boot()
-- keep the main driver's entry points: the button driver's own replace the globals
local MAIN = { ExecuteCommand = ExecuteCommand }
local MAIN_ID = 100

local root = package.path:match("^([^;]*)drivers/main/%?%.lua") or ""
local BTN_ID = 700
local real_id = C4.GetDeviceID
local function as_button() C4.GetDeviceID = function() return BTN_ID end end
local function as_main() C4.GetDeviceID = real_id end
as_button()
dofile(root .. "drivers/control/driver.lua")
Properties["Main Driver"] = tostring(MAIN_ID); Properties["Show"] = "Whole home"
mock.sent_devices, mock.proxy_out = {}, {}
OnDriverLateInit()
local reg = mock.sent_devices[1]
T.eq(reg.id, MAIN_ID, "registers with the main driver"); T.eq(reg.cmd, "IO_REGISTER_VIEW", "IO_REGISTER_VIEW"); T.eq(reg.params.KIND, "control", "as a Control button")
-- the first is lost (the main driver still starting): it asks again 5 s later
mock.sent_devices = {}
mock.advance(6)
T.eq(mock.sent_devices[1] and mock.sent_devices[1].cmd, "IO_REGISTER_VIEW", "registers again after 5 s")

-- the main driver answers
as_main()
mock.sent_devices = {}
MAIN.ExecuteCommand("IO_REGISTER_VIEW", reg.params)
local info = mock.sent_devices[1]
T.eq(info.cmd, "IO_VIEW_INFO", "main answers")
as_button()
ExecuteCommand(info.cmd, info.params)
T.eq(mock.last_proxy(5001, "URL_CHANGED"), nil, "no page: a plain button")
T.eq(mock.last_proxy(5001, "ICON_CHANGED").params.icon, "enabled", "icon: on")
T.ok(mock.prop_lists["Show"]:find("Kitchen", 1, true), "Show lists the rooms")
T.eq(Properties["Status"], "the whole home: On (4 rooms in Show)", "status: what it switches, and how many rooms it was given")
mock.sent_devices = {}
mock.advance(20)
T.eq(#mock.sent_devices, 0, "answered: no more registering")
-- Composer forgot the list (a project reload puts back driver.xml's "Whole home"): filled again (0.6.7)
mock.prop_lists["Show"] = "Whole home"
as_button(); ExecuteCommand(info.cmd, info.params)
T.ok(mock.prop_lists["Show"]:find("Kitchen", 1, true), "filled again at each answer, even with the same rooms")
mock.prop_lists["Show"] = "Whole home"
as_button(); mock.advance(125)
T.ok(mock.prop_lists["Show"]:find("Kitchen", 1, true), "and every 2 minutes")
mock.sent_devices = {}

-- one room: the kitchen
Properties["Show"] = "Kitchen"
mock.sent_devices = {}
OnPropertyChanged("Show")
reg = mock.sent_devices[1]
T.eq(reg.params.ROOM, "kit", "registers for the kitchen")
as_main(); mock.sent_devices = {}
MAIN.ExecuteCommand("IO_REGISTER_VIEW", reg.params)
info = mock.sent_devices[1]
as_button(); ExecuteCommand(info.cmd, info.params)

-- a press (the uibutton proxy sends SELECT): toggles the kitchen off
local function press()
  mock.advance(1)   -- (apart from the last press)
  as_button(); mock.sent_devices = {}
  ReceivedFromProxy(5001, "SELECT", {})
  local cmd = mock.sent_devices[1]
  as_main(); mock.sent_devices = {}
  if cmd then MAIN.ExecuteCommand(cmd.cmd, cmd.params) end
  local back = mock.sent_devices[#mock.sent_devices]
  as_button()
  if back then ExecuteCommand(back.cmd, back.params) end
  return cmd
end
local cmd = press()
T.eq(cmd.cmd, "IO_CONTROL_TOGGLE", "a press goes to the main driver"); T.eq(cmd.params.ROOM, "kit", "for its room")
T.eq(S.settings.control.rooms.kit, false, "kitchen off")
T.eq(mock.last_proxy(5001, "ICON_CHANGED").params.icon, "disabled", "icon: off")
T.eq(S.settings.control.enabled, true, "the whole home untouched")
press()
T.eq(S.settings.control.rooms.kit, nil, "pressed again: back on")
T.eq(mock.last_proxy(5001, "ICON_CHANGED").params.icon, "enabled", "icon: on")
-- a double tap is one press
mock.advance(1)
as_button(); mock.sent_devices = {}
ReceivedFromProxy(5001, "SELECT", {}); ReceivedFromProxy(5001, "SELECT", {})
T.eq(#mock.sent_devices, 1, "double tap: one toggle")

-- Touchscreen Control: Not allowed, a press changes nothing (and the icon is put back)
as_main()
mock.clock = mock.clock + 5
Properties["Touchscreen Control"] = "Not allowed"
MAIN.ExecuteCommand("IO_CONTROL_TOGGLE", { DEVICE_ID = "700", ROOM = "kit" })
T.eq(S.settings.control.rooms.kit, nil, "not allowed: unchanged")
Properties["Touchscreen Control"] = "Allowed"

-- Room Name typed in (when Composer doesn't show the list) wins over Show
as_button()
Properties["Room Name"] = "  living room "
OnPropertyChanged("Room Name")
local rr = mock.sent_devices[#mock.sent_devices]
T.eq(rr.params.ROOM, "liv", "Room Name: the living room")
as_main(); mock.sent_devices = {}
MAIN.ExecuteCommand("IO_REGISTER_VIEW", rr.params)
as_button(); ExecuteCommand(mock.sent_devices[1].cmd, mock.sent_devices[1].params)
T.ok(Properties["Status"]:find("^Living Room: On"), "status names it: " .. Properties["Status"])
Properties["Room Name"] = "Attic"
OnPropertyChanged("Room Name")
T.eq(mock.sent_devices[#mock.sent_devices].params.ROOM, "?attic", "a room that isn't there")
Properties["Room Name"] = ""

-- whole home: a press toggles the whole home
as_button()
Properties["Show"] = "Whole home"
OnPropertyChanged("Show")
local r2 = mock.sent_devices[#mock.sent_devices]
as_main(); mock.sent_devices = {}
MAIN.ExecuteCommand("IO_REGISTER_VIEW", r2.params)
as_button(); ExecuteCommand(mock.sent_devices[1].cmd, mock.sent_devices[1].params)
press()
T.eq(S.settings.control.enabled, false, "whole home off")
T.eq(mock.last_proxy(5001, "ICON_CHANGED").params.icon, "disabled", "icon: off")
press()
T.eq(S.settings.control.enabled, true, "back on")

-- a keypad turns the kitchen off: a whole-home button shows partial
as_main(); mock.sent_devices = {}
S.control_set(false, { "kit" }, "keypad")
local st = mock.sent_devices[1]
T.eq(st.cmd, "IO_VIEW_STATE", "pushed"); T.eq(st.params.ICON, "partial", "some rooms off")

-- Icon Style: Ring shows the same state with ring_ in front
as_button()
Properties["Icon Style"] = "Ring"
OnPropertyChanged("Icon Style")
T.eq(mock.last_proxy(5001, "ICON_CHANGED").params.icon, "ring_enabled", "ring style")
as_main(); S.control_set(true, { "kit" }, "keypad")
as_button()

-- keypad connections (0.4.7): this button's room, through the main driver; LEDs follow
local function relay_main()
  local cmd = mock.sent_devices[#mock.sent_devices]
  as_main(); mock.sent_devices = {}
  if cmd then MAIN.ExecuteCommand(cmd.cmd, cmd.params) end
  local back = mock.sent_devices[#mock.sent_devices]
  as_button()
  if back then ExecuteCommand(back.cmd, back.params) end
  return cmd
end
Properties["Show"] = "Kitchen"
OnPropertyChanged("Show")
relay_main()
mock.proxy_out = {}
ReceivedFromProxy(302, "REQUEST_BUTTON_COLORS", {})
T.eq(mock.last_proxy(302, "BUTTON_COLORS").params.ON_COLOR.COLOR_STR, "00c800", "toggle LED: enabled colour")
T.eq(mock.last_proxy(302, "MATCH_LED_STATE").params.STATE, "1", "toggle LED lit: on")
mock.sent_devices = {}
ReceivedFromProxy(301, "DO_CLICK", {})
local kp = relay_main()
T.eq(kp.cmd, "IO_CONTROL_KEYPAD", "keypad press goes to the main driver"); T.eq(kp.params.KIND, "disable", "disable"); T.eq(kp.params.ROOM, "kit", "its room")
T.eq(S.settings.control.rooms.kit, false, "keypad: kitchen off")
T.eq(mock.last_proxy(5001, "ICON_CHANGED").params.icon, "ring_disabled", "icon follows, in its style")
T.eq(mock.last_proxy(301, "MATCH_LED_STATE").params.STATE, "1", "disable LED lit")
T.eq(mock.last_proxy(300, "MATCH_LED_STATE").params.STATE, "0", "enable LED out")
mock.sent_devices = {}
ReceivedFromProxy(302, "DO_CLICK", {})
relay_main()
T.eq(S.settings.control.rooms.kit, nil, "toggle: back on")
T.eq(mock.last_proxy(302, "MATCH_LED_STATE").params.STATE, "1", "toggle LED lit")
-- the whole home off: the kitchen's toggle LED in the whole-home-off colour
as_main(); mock.sent_devices = {}
S.control_set(false, "home", "programming")
local push = mock.sent_devices[#mock.sent_devices]
as_button(); ExecuteCommand(push.cmd, push.params)
T.eq(mock.last_proxy(302, "BUTTON_COLORS").params.OFF_COLOR.COLOR_STR, "c87800", "whole home off colour")
T.eq(mock.last_proxy(302, "MATCH_LED_STATE").params.STATE, "0", "toggle LED out")
as_main(); S.control_set(true, "home", "programming")
as_button()
Properties["Icon Style"] = "Glass switch"; OnPropertyChanged("Icon Style")

-- the main driver goes quiet: offline after 30 s
as_button()
Properties["Main Driver"] = "999"
OnPropertyChanged("Main Driver")
mock.advance(31)
T.eq(mock.last_proxy(5001, "ICON_CHANGED").params.icon, "offline", "offline icon")
as_main()
return T.n
