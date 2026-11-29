-- lib/floorplan.lua on its own: cleaning what the page sends, the room graph, and the setup checks
local T = require("t")
local X = require("fixtures")
local FP = require("lib.floorplan")
local J = require("lib.json")

local known = {}
for _, id in ipairs({ 201, 202, 203, 204 }) do known[id] = { kind = "light", name = "Light " .. id } end
for _, id in ipairs({ 301, 302, 303 }) do known[id] = { kind = "sensor", name = "Sensor " .. id } end
local live = { [301] = { seen = true }, [302] = { seen = true }, [303] = { seen = true } }

-- a whole plan passes and survives a JSON round trip unchanged
local fp = assert(FP.clean(X.plan()))
T.eq(#fp.floors, 2, "floors"); T.eq(#fp.rooms, 4, "rooms"); T.eq(#fp.openings, 3, "openings"); T.eq(#fp.devices, 7, "devices")
local again = assert(FP.clean(J.decode(J.encode(fp))))
T.eq(J.encode(again), J.encode(fp), "clean is stable")
T.eq(fp.devices[3].light_type, "switch", "light type kept")
T.eq(fp.devices[1].light_type, "dimmer", "light type defaults to dimmer")
T.eq(fp.devices[5].cone, 360, "sensor cone defaults to a full circle")

local c = FP.checks(fp, known, live)
T.ok(c.ready, "complete plan is ready: " .. ((c.blocks[1] or {}).text or ""))
T.eq(c.summary, "Ready for Record", "summary")
T.eq(c.counts.lights, 4, "lights counted")

-- bad input is dropped or refused
local raw = X.plan()
raw.rooms[1].points = { { 0, 0 }, { 1, 1 } }           -- two corners: not a room
raw.openings[#raw.openings + 1] = { id = "o9", floor = "f1", x = 0, y = 0, rooms = { "kit", "nowhere" } }
raw.devices[#raw.devices + 1] = { id = "abc", kind = "light", floor = "f1", x = 0, y = 0 }
raw.devices[#raw.devices + 1] = { id = 201, kind = "light", floor = "f1", x = 0, y = 0 }   -- placed twice
raw.rooms[2].name = string.rep("x", 100)
raw.rooms[2].color = "red"
local bad = assert(FP.clean(raw))
T.eq(#bad.rooms, 3, "room with two corners dropped")
T.eq(#bad.openings, 0, "openings to a missing room dropped (all three were the hall's)")
T.eq(#bad.devices, 7, "device with a bad id and a duplicate dropped")
T.eq(#bad.rooms[1].name, FP.LIMITS.name, "long name cut")
T.eq(bad.rooms[1].color, "#6c8ebf", "bad colour replaced")
T.eq(bad.devices[1].room, J.null, "light in a dropped room has no room")
T.ok(not FP.clean({ floors = {} }), "no floors refused")
local sl = X.plan(); sl.openings[1].type = "sliding"
T.eq(assert(FP.clean(sl)).openings[1].type, "sliding", "a sliding door is kept")
sl.openings[1].type = "garage"; sl.openings[1].width = 4.8
local gd = assert(FP.clean(sl)).openings[1]
T.eq(gd.type, "garage", "a garage door is kept"); T.eq(gd.width, 4.8, "a double garage door's width")
T.ok(FP.graph(assert(FP.clean(sl))).hall.kit, "people walk through it, like a door")
sl.openings[1].width = nil
sl.openings[1].type = "revolving"
T.eq(assert(FP.clean(sl)).openings[1].type, "door", "an unknown kind becomes a door")
local g5 = X.plan(); g5.grid = 0.05
T.eq(assert(FP.clean(g5)).grid, 0.05, "a 5 cm grid is kept")
g5.grid = 0.01
T.eq(assert(FP.clean(g5)).grid, 0.05, "finer than 5 cm becomes 5 cm")
T.ok(not FP.clean("x"), "not a table refused")

-- each check
local function blocks_of(p) local r = {} for _, b in ipairs(FP.checks(assert(FP.clean(p)), known, live).blocks) do r[#r + 1] = b.text end return table.concat(r, "\n") end
local p = X.plan(); p.devices[5].covers = {}
local cc = FP.checks(assert(FP.clean(p)), known, live)
T.ok(not cc.ready, "hall lights without a sensor block")
T.ok(blocks_of(p):find("Hall has lights but no motion sensor", 1, true), "names the room")
T.has(cc.warnings, function(w) return w.text:find("doesn't cover any room", 1, true) end, "sensor covering nothing warns")
p.rooms[1].manual_only = true
T.ok(not blocks_of(p):find("Hall has lights", 1, true), "manual only room is fine")

p = X.plan(); table.remove(p.openings, 3)   -- no stairs: the landing is cut off
T.ok(blocks_of(p):find("joins Landing to the rest", 1, true), "island named")
p.rooms[4].island_ok = true
local ci = FP.checks(assert(FP.clean(p)), known, live)
T.ok(ci.ready, "island marked Not connected is fine")
T.has(ci.warnings, function(w) return w.text:find("Landing has no openings", 1, true) end, "but warns")

local quiet = { [301] = { seen = true }, [302] = { seen = true } }
T.ok(FP.checks(fp, known, quiet).blocks[1].text:find("hasn't reported yet", 1, true), "silent sensor blocks")
local gone = {}
for k, v in pairs(known) do gone[k] = v end
gone[203] = nil
T.ok(FP.checks(fp, gone, live).blocks[1].text:find("isn't a light in this project", 1, true), "removed device blocks")
T.ok(not FP.checks(FP.empty(), known, live).ready, "empty plan isn't ready")

-- groups across floors
local g = FP.groups(fp)
T.eq(#g, 1, "one group with the stairs")
T.eq(#g[1], 4, "all four rooms")

-- a room's name, AV icons and control badge moved by hand are kept; bad ones dropped
do
  local raw = X.plan()
  raw.rooms[1].marks = { name = { 1.5, 6.2 }, av = { "x", 2 }, ctl = { 2.6, 0.4 }, other = { 1, 1 } }
  local m = FP.clean(raw).rooms[1].marks
  T.eq(m.name[1], 1.5, "name position kept"); T.eq(m.ctl[2], 0.4, "control badge kept")
  T.eq(m.av, nil, "an unreadable one dropped"); T.eq(m.other, nil, "unknown ones dropped")
  T.eq(FP.clean(X.plan()).rooms[2].marks, J.null, "none moved: null")
end

return T.n
