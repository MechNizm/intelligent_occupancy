-- Open-plan rooms (edges that meet) and rooms watched through a neighbour's sensor (a toilet off the hall)
local T = require("t")
local X = require("fixtures")
local mock = require("c4mock")
local FP = require("lib.floorplan")
local MD = require("lib.model")
local J = require("lib.json")

local function rect(x, y, w, h) return { { x, y }, { x + w, y }, { x + w, y + h }, { x, y + h } } end

-- open plan: edges that meet join rooms; a gap (a wall) doesn't
local fp = assert(FP.clean({ floors = { { id = "f1", name = "G", w = 20, h = 10 } }, rooms = {
  { id = "kit", floor = "f1", name = "Kitchen", points = rect(0, 0, 4, 4) },
  { id = "din", floor = "f1", name = "Dining", points = rect(4, 0, 4, 4) },        -- edge on x = 4: open plan
  { id = "bed", floor = "f1", name = "Bedroom", points = rect(8.15, 0, 4, 4) },    -- 15 cm wall gap: not joined
  { id = "nook", floor = "f1", name = "Nook", points = rect(0, 4, 0.2, 0.2) },     -- touches for only 20 cm: not joined
} }))
local pairs_ = FP.open_pairs(fp)
T.eq(#pairs_, 1, "one open-plan pair"); T.eq(pairs_[1][1] .. "+" .. pairs_[1][2], "kit+din", "kitchen and dining")
local g = FP.graph(fp)
T.ok(g.kit.din and g.din.kit, "joined both ways"); T.ok(not g.din.bed, "a wall gap doesn't join")
local c = FP.checks(fp, {}, {})
T.has(c.blocks, function(b) return b.text:find("joins Bedroom", 1, true) end, "the bedroom still needs a door")
T.ok(not c.blocks[1].text:find("Dining", 1, true) and not c.blocks[1].text:find("Kitchen", 1, true), "kitchen and dining need none")

-- a toilet off the hall, with a light but no sensor
X.project(mock)
mock.add_light(205, "Toilet Light", "Toilet", 0)
local plan = X.plan()
table.insert(plan.rooms, { id = "wc", floor = "f1", name = "Toilet", type = "bathroom", points = rect(0, 8.15, 3, 2) })
table.insert(plan.openings, { id = "o4", type = "door", floor = "f1", x = 1.5, y = 8.07, rooms = { "hall", "wc" } })
table.insert(plan.devices, { id = 205, kind = "light", floor = "f1", x = 1.5, y = 9, room = "wc" })
mock.clock = os.time({ year = 2026, month = 11, day = 2, hour = 6, min = 0, sec = 0 })
mock.boot()
local _, r = mock.api("PUT", "/api/floorplan", { floorplan = plan, base_rev = 0 })
T.has(r.checks.blocks, function(b) return b.text:find("Toilet has lights but no motion sensor", 1, true) end, "toilet light flagged without a sensor")
plan.rooms[#plan.rooms].via = "hall"
_, r = mock.api("PUT", "/api/floorplan", { floorplan = plan, base_rev = r.rev })
T.ok(r.checks.ready, "watched through the hall: no longer a problem: " .. ((r.checks.blocks[1] or {}).text or ""))
T.eq(r.floorplan.rooms[#r.floorplan.rooms].via, "hall", "kept")
plan.rooms[#plan.rooms].via = "kit"   -- not next to the toilet
local _, r2 = mock.api("PUT", "/api/floorplan", { floorplan = plan, base_rev = r.rev })
T.has(r2.checks.blocks, function(b) return b.text:find("no door or opening joins them", 1, true) end, "a room it doesn't join is refused")
plan.rooms[#plan.rooms].via = "hall"
mock.api("PUT", "/api/floorplan", { floorplan = plan, force = true })

-- in Record: hall motion, the toilet light on: they're in the toilet; hall motion later: they've come out
mock.api("PUT", "/api/mode", { mode = "Record" })
local H = X.mornings(mock, 0)
local function visit()
  H.at(9, 0); H.motion(301); H.wait(6); H.light(205, 100)
  T.eq(mock.vars["Toilet Occupied"], "1", "in the toilet")
  H.wait(10); H.motion(301)                              -- the hall sensor seeing them go in (within 15 s): still in
  T.eq(mock.vars["Toilet Occupied"], "1", "motion just after going in isn't them coming out")
  H.wait(240)
  T.eq(mock.vars["Toilet Occupied"], "1", "still occupied: no vacancy timer without a sensor")
  H.motion(301)                                          -- coming out through the hall
  T.eq(mock.vars["Toilet Occupied"], "0", "hall motion: they've left the toilet")
  H.wait(5); H.light(205, 0); H.wait(900); H.next_day()
end
for _ = 1, 13 do visit() end   -- counts fade: thirteen visits over a few weeks are worth more than eight
local m = S.L.model
local lk
for _, x in ipairs(MD.links(m, "wd:morning", "wc")) do if x.light == 205 then lk = x end end
T.ok(lk and lk.linked, "the toilet light is linked to the toilet")
local nx = MD.next_rooms(m, "wd:morning", nil, "hall")
local to_wc = false
for _, x in ipairs(nx) do if x.room == "wc" then to_wc = true end end
T.ok(to_wc, "moves hall -> toilet learned")
local out = MD.next_rooms(m, "wd:morning", nil, "wc")
T.eq(out[1] and out[1].room, "hall", "and toilet -> hall")

-- turning the light off on the way out also ends the visit
H.at(9, 0); H.motion(301); H.wait(6); H.light(205, 100); H.wait(120); H.light(205, 0)
T.eq(mock.vars["Toilet Occupied"], "0", "light off: left")
return T.n
