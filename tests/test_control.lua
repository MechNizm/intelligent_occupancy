-- Automatic control on / off: whole home and per room, keypads (Button Link connections and LEDs), programming,
-- the pages (Composer and touchscreens, with the PIN), the schedule, the companion button, and a reboot
local T = require("t")
local X = require("fixtures")
local mock = require("c4mock")
local C = require("lib.control")
local J = require("lib.json")

-- the module on its own
local cfg = C.default()
T.eq(C.room_on(cfg, "kit"), true, "on by default")
C.set(cfg, false, { "kit" })
local on, why = C.room_on(cfg, "kit"); T.eq(on, false, "room off"); T.eq(why, "room", "by itself")
C.set(cfg, false, "home")
on, why = C.room_on(cfg, "liv"); T.eq(on, false, "home off"); T.eq(why, "home", "held off by the whole home")
C.set(cfg, true, { "kit" }); T.eq(cfg.rooms.kit, nil, "back on: forgotten")
T.eq(C.hex("0,200,0"), "00c800", "colour property"); T.eq(C.rgb("c87800"), "200,120,0", "and back")
local led = C.led("toggle", false, "home", C.LEDS); T.eq(led.off, C.LEDS.home_off, "held off: the whole-home-off colour"); T.eq(led.state, "0", "not lit")
led = C.led("disable", false, "room", C.LEDS); T.eq(led.state, "1", "disable button lit while off")
local slots, gone = C.slots({}, { "a", "b" })
T.eq(slots.a.enable, 1000, "first room's bindings"); T.eq(slots.b.toggle, 1005, "second room's")
local known = { a = 0, b = 1, _next = 2 }
slots, gone = C.slots(known, { "b", "c" })
T.eq(gone.a, 0, "a room gone"); T.eq(slots.b.enable, 1003, "kept its slot"); T.eq(slots.c.enable, 1000, "a new room takes the free slot")
local days = { true, true, true, true, true, true, true }
local sch, err = C.clean_schedule({ { id = "s1", time = "22:30", days = days, action = "disable", target = "home" },
  { id = "s2", time = "7:00", days = days, action = "enable", target = "rooms", rooms = { "kit", "nowhere" } } }, { kit = true })
T.ok(sch, tostring(err)); T.eq(sch[2].time, "07:00", "time tidied"); T.eq(#sch[2].rooms, 1, "unknown rooms dropped")
T.eq(select(2, C.clean_schedule({ { id = "x", time = "25:00", days = days, action = "enable" } }, {})), "Schedule entry 1: the time must be HH:MM", "bad time refused")
local d0 = os.time({ year = 2026, month = 11, day = 27, hour = 12, min = 0 })
local due = C.due(sch, d0, d0 + 12 * 3600)
T.eq(#due, 1, "22:30 is due by midnight"); T.eq(due[1].entry.id, "s1", "the right one")
due = C.due(sch, d0 - 6 * 3600, d0 + 21 * 3600)   -- 06:00 to 09:00 next day, more than a day: from a day back
T.eq(#due, 2, "a day back at most: both")

-- through the driver
X.project(mock)
local St = require("lib.store")
local FP = require("lib.floorplan")
St.save("floorplan", FP.clean(X.plan()), mock.clock - 60)
mock.boot()
T.eq(mock.dyn_bindings[1000] ~= nil, true, "each room has keypad connections")
local by_name = {}
for id, name in pairs(mock.dyn_bindings) do by_name[name] = id end
local kit_toggle = by_name["Kitchen: Toggle automatic control"]
T.ok(kit_toggle ~= nil, "named after the room")
T.eq(mock.vars["CONTROL_ENABLED"], "1", "on"); T.eq(mock.vars["Kitchen Automatic Control"], "1", "room variable")
T.eq(mock.last_proxy(500, "MATCH_LED_STATE").params.STATE, "1", "whole-home Enable LED lit")
T.eq(mock.last_proxy(kit_toggle, "BUTTON_COLORS").params.ON_COLOR.COLOR_STR, "00c800", "LED colours sent")
T.eq(mock.last_proxy(kit_toggle, "BUTTON_COLORS").notify, "NOTIFY", "as the Security Light does")

-- a keypad button: toggle the kitchen off
ReceivedFromProxy(kit_toggle, "DO_CLICK", {})
T.eq(mock.vars["Kitchen Automatic Control"], "0", "kitchen off")
T.eq(mock.last_proxy(kit_toggle, "MATCH_LED_STATE").params.STATE, "0", "its LED shows it")
T.eq(mock.vars["CONTROL_OFF_ROOMS"], "Kitchen", "listed")
T.eq(mock.count_event("Room Control Disabled"), 1, "event"); T.eq(mock.vars["LAST_CONTROL_ROOM"], "Kitchen", "for that room")
local _, lv = mock.api("GET", "/api/live")
T.eq(lv.live["ctl:kit"].on, false, "the plan shows it off"); T.eq(lv.live["ctl:kit"].why, "room", "by itself")
T.eq(lv.live["ctl:hall"].on, true, "the hall on")
-- the keypad asks for its colours
mock.proxy_out = {}
ReceivedFromProxy(kit_toggle, "REQUEST_BUTTON_COLORS", {})
T.ok(mock.last_proxy(kit_toggle, "BUTTON_COLORS") ~= nil, "colours sent again")

-- programming: the whole home off, then the kitchen back on by name
ExecuteCommand("DISABLE_CONTROL", {})
T.eq(mock.vars["CONTROL_ENABLED"], "0", "whole home off"); T.eq(mock.count_event("Control Disabled"), 1, "event")
T.eq(mock.last_proxy(500, "MATCH_LED_STATE").params.STATE, "0", "Enable LED out"); T.eq(mock.last_proxy(501, "MATCH_LED_STATE").params.STATE, "1", "Disable LED lit")
T.eq(TestCondition("CONTROL_ENABLED", { VALUE = "True" }), false, "conditional")
local hall_toggle = by_name["Hall: Toggle automatic control"]
T.eq(mock.last_proxy(hall_toggle, "BUTTON_COLORS").params.OFF_COLOR.COLOR_STR, "c87800", "a room held off by the whole home: amber")
ExecuteCommand("ENABLE_ROOM_CONTROL", { Room = "kitchen" })
T.eq(S.settings.control.rooms.kit, nil, "kitchen on itself"); T.eq(mock.vars["Kitchen Automatic Control"], "0", "but the whole home is still off")
local list = GetCommandParamList("ENABLE_ROOM_CONTROL", "Room")
T.eq(list[1], "Hall", "rooms offered in programming")
ExecuteCommand("TOGGLE_CONTROL", {})
T.eq(mock.vars["CONTROL_ENABLED"], "1", "toggled back on")

-- LED colours from Composer
Properties["Enabled LED Color"] = "0,0,255"
OnPropertyChanged("Enabled LED Color")
T.eq(S.settings.control.leds.enabled, "0000ff", "saved")
T.eq(mock.last_proxy(500, "BUTTON_COLORS").params.ON_COLOR.COLOR_STR, "0000ff", "sent to the keypads")

-- the pages
local st, c = mock.api("PUT", "/api/control", { room = "liv", on = false })
T.eq(st, 200, "from the Setup tab"); T.eq(mock.vars["Living Room Automatic Control"], "0", "living room off")
local living
for _, r in ipairs(c.rooms) do if r.id == "liv" then living = r end end
T.eq(living.on, false, "reported")
-- a touchscreen: allowed, then a PIN, then not allowed
local function nav(method, path, body) return J.decode(S.nav_request(method, path, body and J.encode(body) or "")) end
local r = nav("PUT", "/api/control", { room = "liv", on = true })
T.eq(r.status, 200, "a touchscreen may"); T.eq(mock.vars["Living Room Automatic Control"], "1", "living room on")
Properties["Touchscreen PIN"] = "1234"
r = nav("PUT", "/api/control", { toggle = "home" }); T.eq(r.status, 403, "PIN needed"); T.eq(r.data.pin, true, "the page asks for it")
r = nav("PUT", "/api/control", { toggle = "home", pin = "0000" }); T.eq(r.data.error, "Wrong PIN", "wrong PIN")
r = nav("PUT", "/api/control", { toggle = "home", pin = "1234" }); T.eq(r.status, 200, "right PIN"); T.eq(mock.vars["CONTROL_ENABLED"], "0", "home off")
Properties["Touchscreen Control"] = "Not allowed"
r = nav("PUT", "/api/control", { toggle = "home", pin = "1234" }); T.eq(r.status, 403, "not allowed")
r = nav("GET", "/api/control"); T.eq(r.status, 200, "but it can still look"); T.eq(r.data.touch.allowed, false, "and is told")
r = nav("PUT", "/api/control/schedule", { schedule = {} }); T.eq(r.status, 403, "the schedule only from Composer")
Properties["Touchscreen Control"] = "Allowed"; Properties["Touchscreen PIN"] = ""
mock.api("PUT", "/api/control", { enabled = true })

-- the schedule: the kitchen off at 22:30 every day, the whole home off at 23:00, the kitchen back on at 06:30
local function at(h, m) local d = os.date("*t", mock.clock); return os.time({ year = d.year, month = d.month, day = d.day, hour = h, min = m, sec = 0 }) end
mock.clock = at(20, 0)
st = mock.api("PUT", "/api/control/schedule", { schedule = {
  { id = "a", time = "22:30", days = days, action = "disable", target = "rooms", rooms = { "kit" } },
  { id = "b", time = "23:00", days = days, action = "disable", target = "home" },
  { id = "c", time = "06:30", days = days, action = "enable", target = "rooms", rooms = { "kit" } } } })
T.eq(st, 200, "schedule saved")
S.control_tick(at(22, 30) + 10)
T.eq(mock.vars["Kitchen Automatic Control"], "0", "22:30: kitchen off"); T.eq(mock.vars["CONTROL_ENABLED"], "1", "home still on")
-- the controller restarts at 23:30: it missed 23:00, and catches up
mock.clock = at(23, 30)
mock.files["settings.json"] = mock.files["settings.json"]   -- (the saved copies stay: that's the point)
mock.boot()
T.eq(mock.vars["CONTROL_ENABLED"], "0", "23:00 caught up after the restart")
T.eq(S.settings.control.rooms.kit, false, "kitchen still off after the restart")
T.ok(mock.dyn_bindings[kit_toggle] == "Kitchen: Toggle automatic control", "keypad connections added again with the same ids")
-- turned back on by hand at 23:45; a restart at 23:50 doesn't undo it
mock.clock = at(23, 45)
ExecuteCommand("ENABLE_CONTROL", {})
mock.clock = at(23, 50)
mock.boot()
T.eq(mock.vars["CONTROL_ENABLED"], "1", "a change by hand isn't undone by the schedule's catch-up")
local _, ci = mock.api("GET", "/api/control")
T.eq(ci.next[1].id, "c", "next: 06:30")

-- Shadow mode still scores a disabled room (from 0.4.5), and marks its decisions
local SH = require("lib.shadow")
local stt, stats = SH.new(), { days = {} }
local ctx = { band = function() return "weekday:morning" end, levels = { [202] = 100 }, held = function(rm) return rm == "kit" end }
SH.enter(stt, stats, { bands = {} }, ctx, "kit", mock.clock)
SH.leave(stt, stats, ctx, "kit", { on = { [202] = true }, before = {}, lights = { 202 } }, mock.clock + 600)
local day = stats.days[os.date("%Y-%m-%d", mock.clock + 600)]
T.ok(day and day.on_miss == 1 and day.vac == 1, "control off: scored all the same")
local last = stt.recent[#stt.recent]
T.ok(last and last.kind == "off" and last.ctl_off == true, "and the decision is marked control off")
-- Auto mode still leaves it alone
local AU = require("lib.auto")
local sent = {}
local env = { send = function(l, v) sent[#sent + 1] = l end, level = function() return 0 end, occupied = function() return false end,
  rooms_of = function() return {} end, room = function() return { automation = "full" } end, paused = function() return false end,
  night_band = function() return false end, dark = function() return true end, motion_age = function() return nil end,
  skip_path = function() return false end, is_switch = function() return false end, path_s = 300, hold_s = 1800, warn_s = 30,
  off_empty = true, override = function() end, count = function() end, note = function() end }
local model = { bands = {} }
local MD = require("lib.model")
local links = MD.links
MD.links = function() return { { light = 202, linked = true, level = 80 } } end
AU.enter(AU.new(), env, model, ctx, "kit", mock.clock)
T.eq(#sent, 0, "Auto: nothing turned on in a room with control off")
MD.links = links

-- the companion button registers, gets its page and icon, and hears when it changes
mock.sent_devices = {}
ExecuteCommand("IO_REGISTER_VIEW", { DEVICE_ID = "777", ROOM = "kit" })
local info = mock.sent_devices[#mock.sent_devices]
T.eq(info.id, 777, "answered to that button"); T.eq(info.cmd, "IO_VIEW_INFO", "its info")
T.ok(info.params.WEB_URL:find("control.html", 1, true) and info.params.WEB_URL:find("room=kit", 1, true), "the control page for its room")
T.eq(info.params.ICON, "disabled", "kitchen off"); T.ok(info.params.ROOMS:find("kit=Kitchen", 1, true), "the rooms, for its Show property")
mock.sent_devices = {}
mock.api("PUT", "/api/control", { room = "kit", on = true })
T.eq(mock.sent_devices[1].cmd, "IO_VIEW_STATE", "told of the change"); T.eq(mock.sent_devices[1].params.ICON, "enabled", "on now")
mock.sent_devices = {}
mock.api("PUT", "/api/control", { room = "liv", on = false })
T.eq(#mock.sent_devices, 0, "nothing sent when its icon doesn't change")

-- a room taken off the plan loses its keypad connections and variable
local fp = X.plan()
table.remove(fp.rooms, 3)   -- the living room
fp.openings[2] = nil
mock.api("PUT", "/api/floorplan", { floorplan = fp, force = true })
T.ok(by_name["Living Room: Toggle automatic control"] and mock.dyn_bindings[by_name["Living Room: Toggle automatic control"]] == nil, "its connections removed")
T.eq(mock.vars["Living Room Automatic Control"], nil, "its variable removed")
T.eq(S.settings.control.rooms.liv, nil, "and forgotten")
return T.n
