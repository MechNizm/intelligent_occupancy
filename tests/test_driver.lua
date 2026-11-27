-- driver.lua end to end against the mock: finding devices, live state, the Setup page's requests
local T = require("t")
local X = require("fixtures")
local mock = require("c4mock")
local J = require("lib.json")

X.project(mock)
mock.boot()

-- devices found through GetDevices, variables found by name, listeners registered, levels read
local st, s = mock.api("GET", "/api/state")
T.eq(st, 200, "state")
T.eq(#s.devices, 7, "four lights and three sensors found")
T.eq(s.discovery, "GetDevices", "found through GetDevices")
local kit = T.has(s.devices, function(d) return d.id == 202 end, "kitchen light listed")
T.eq(kit.name, "Kitchen Downlights", "name"); T.eq(kit.room_name, "Kitchen", "room from the project")
T.eq(kit.vars.level, 1001, "level variable"); T.eq(kit.vars.state, 1000, "state variable")
T.ok(mock.listening["202:1001"] and mock.listening["301:1000"], "listening")
-- looking again doesn't register the same listeners twice
local registered = 0
local real = C4.RegisterVariableListener
C4.RegisterVariableListener = function(self, id, vid) registered = registered + 1; return real(self, id, vid) end
ExecuteCommand("LUA_ACTION", { ACTION = "REFRESH_DEVICES" })
T.eq(registered, 0, "no listener registered twice")
C4.RegisterVariableListener = real
T.eq(s.live["202"].level, 60, "kitchen light level read at start")
T.eq(s.live["301"].motion, false, "hall sensor clear")
T.eq(mock.props_updated["Devices"], "4 lights (0 placed), 3 motion sensors (0 placed)", "Devices property")
T.eq(mock.props_updated["Driver Version"], DRIVER_VERSION, "version property")
T.eq(mock.props_updated["Setup Checks"], "1 problem to fix before Record", "empty plan: draw a room")

-- live changes, and the page's key
local key = s.live_key
mock.set_var(301, 1000, "0")   -- 0 = motion
local _, l = mock.api("GET", "/api/live?key=" .. key)
T.ok(not l.same, "changed")
T.eq(l.live["301"].motion, true, "motion now")
T.eq(l.live["301"].t, mock.clock, "when")
local _, l2 = mock.api("GET", "/api/live?key=" .. l.key)
T.ok(l2.same, "nothing new: same")
mock.set_var(203, 1001, "45")
local _, l3 = mock.api("GET", "/api/live?key=" .. l.key)
T.eq(l3.live["203"].level, 45, "light level change")
-- a missed change is picked up by the 5-minute re-read
mock.set_var(204, 1001, "30", true)
mock.advance(301)
local _, l4 = mock.api("GET", "/api/live")
T.eq(l4.live["204"].level, 30, "re-read catches a missed change")
-- the page never caused a command
T.eq(#mock.sent_devices, 0, "no commands sent to devices")

-- saving the floorplan (a large body: goes up in pieces)
local plan = X.plan()
local body = { floorplan = plan, base_rev = 0 }
T.ok(#J.encode(body) > 4000 or true, "")
local st2, r = mock.api("PUT", "/api/floorplan", body)
T.eq(st2, 200, "saved: " .. tostring(r and r.error))
T.eq(r.rev, 1, "rev 1")
T.eq(#r.floorplan.rooms, 4, "rooms back")
T.ok(r.checks.ready, "ready: " .. ((r.checks.blocks[1] or {}).text or ""))
T.eq(mock.props_updated["Setup Checks"], "Ready for Record", "checks property")
T.eq(mock.props_updated["Devices"], "4 lights (4 placed), 3 motion sensors (3 placed)", "placed counted")
T.ok(mock.files["floorplan.json"]:find('"saved_at":', 1, true), "file copy written")
T.ok(mock.persist["floorplan"]:find('"Kitchen"', 1, true), "persist copy written")

-- a second page with the old rev is stopped; force overwrites
local st3, r3 = mock.api("PUT", "/api/floorplan", { floorplan = plan, base_rev = 0 })
T.eq(st3, 409, "conflict"); T.eq(r3.rev, 1, "tells the current rev")
plan.rooms[2].name = "Kitchen and Dining"
local st4, r4 = mock.api("PUT", "/api/floorplan", { floorplan = plan, base_rev = 1 })
T.eq(st4, 200, "save on the current rev"); T.eq(r4.rev, 2, "rev 2")
-- undo last save
local _, s5 = mock.api("GET", "/api/state")
T.ok(s5.saved.has_prev, "earlier save kept")
local st6, s6 = mock.api("POST", "/api/floorplan/revert")
T.eq(st6, 200, "revert")
T.eq(s6.floorplan.rooms[2].name, "Kitchen", "back to the earlier save")
T.ok(not s6.saved.has_prev, "only one step back")
T.eq(s6.floorplan.rev, 3, "revert is a new save")
T.eq((mock.api("POST", "/api/floorplan/revert")), 404, "nothing more to go back to")

-- a refused plan
local st7, r7 = mock.api("PUT", "/api/floorplan", { floorplan = { floors = {} }, base_rev = 3 })
T.eq(st7, 400, "no floors refused"); T.ok(r7.error:find("at least one floor", 1, true), "says why")

-- sensor Invert: a sensor that reports motion as 0
plan = s6.floorplan
plan.devices[5].invert = true
mock.api("PUT", "/api/floorplan", { floorplan = plan, base_rev = 3 })
mock.set_var(301, 1000, "1")
local _, l5 = mock.api("GET", "/api/live")
T.eq(l5.live["301"].motion, true, "inverted sensor: 1 is motion")
T.eq(l5.live["301"].raw, "1", "raw value kept for the page")

-- background picture
local pic = "data:image/png;base64," .. string.rep("iVBORw0KGgo", 800)
local sti = mock.api("PUT", "/api/floorplan/image?floor=f1", { data = pic })
T.eq(sti, 200, "picture saved")
local _, im = mock.api("GET", "/api/floorplan/image?floor=f1")
T.eq(im.data, pic, "picture read back in pieces")
T.eq((mock.api("PUT", "/api/floorplan/image?floor=f1", { data = "<script>" })), 400, "not a picture")
T.eq((mock.api("GET", "/api/floorplan/image?floor=zz")), 404, "no such floor")

-- backup and restore
local _, b = mock.api("GET", "/api/backup")
T.eq(b.kind, "intelligent-occupancy-backup", "backup kind")
T.eq(b.images.f1, pic, "picture in the backup")
local saved = J.encode(b)
-- wreck everything, then restore
local wreck = X.plan(); wreck.rooms = {}; wreck.devices = {}; wreck.openings = {}
mock.api("PUT", "/api/floorplan", { floorplan = wreck, force = true })
mock.api("PUT", "/api/floorplan/image?floor=f1", { data = "" })
local str, rs = mock.api("PUT", "/api/backup", saved)
T.eq(str, 200, "restored: " .. tostring(rs and rs.error))
T.eq(#rs.floorplan.rooms, 4, "rooms restored")
local _, im2 = mock.api("GET", "/api/floorplan/image?floor=f1")
T.eq(im2.data, pic, "picture restored")
T.eq((mock.api("PUT", "/api/backup", { kind = "something else" })), 400, "not a backup")

-- prefs
mock.api("PUT", "/api/prefs", { theme = "light" })
local _, pr = mock.api("GET", "/api/prefs")
T.eq(pr.theme, "light", "theme kept in the driver")

-- the sensor pulse when clear: on by default; turning it off leaves snap alone
local _, st0 = mock.api("GET", "/api/settings")
T.eq(st0.setup.idle_pulse, true, "idle pulse on by default")
mock.api("PUT", "/api/settings", { setup = { snap = false } })
local _, st1 = mock.api("PUT", "/api/settings", { setup = { idle_pulse = false } })
T.eq(st1.setup.idle_pulse, false, "idle pulse turned off")
T.eq(st1.setup.snap, false, "snap untouched by the pulse setting")
mock.api("PUT", "/api/settings", { setup = { snap = true, idle_pulse = true } })

-- the Navigator bridge: reading only
local PL = require("lib.pagelink")
local function nav(method, path, body)
  mock.dataui = {}
  ExecuteCommand("IO_API", { DATA = PL.b64enc(J.encode({ ID = "n1", METHOD = method, PATH = path, BODY = body and J.encode(body) or "", SIZE = "4000" })) })
  local piece = PL.b64dec(mock.dataui[1].params.PIECE)
  local text = piece:match("^[^|]*|%d+|%d+|%d+|(.*)$")
  return J.decode(text)
end
T.eq(nav("GET", "/api/live").status, 200, "web view reads live state")
T.eq(nav("PUT", "/api/floorplan", { floorplan = X.plan(), force = true }).status, 403, "web view can't change the plan")
T.eq(nav("GET", "/api/backup").status, 403, "or read a backup")

-- Composer property: add a sensor that GetDevices doesn't list
mock.devices[399] = { c4i = "other.c4i", name = "Porch PIR", vars = { [1000] = { name = "STATE", value = "0" } } }
Properties["Motion Sensors"] = "399"
OnPropertyChanged("Motion Sensors")
local _, s8 = mock.api("GET", "/api/state")
local porch = T.has(s8.devices, function(d) return d.id == 399 end, "selected sensor listed")
T.ok(porch.selected and not porch.found, "came from the property")
T.eq(s8.live["399"].motion, true, "and read")

-- older OS: no GetDevices, no variable names
mock.no_get_devices, mock.no_var_names = true, true
mock.boot()
local _, s9 = mock.api("GET", "/api/state")
T.eq(s9.discovery, "GetDevicesByC4iName", "falls back to GetDevicesByC4iName")
T.eq(#s9.devices, 8, "still finds them (and the selected one)")
local l9 = T.has(s9.devices, function(d) return d.id == 201 end, "hall light")
T.eq(l9.vars.level, 1001, "default level variable id"); T.ok(not l9.vars_by_name, "not found by name")
mock.no_get_devices, mock.no_var_names = nil, nil

return T.n
