-- Auto mode: lights the room ahead (each room's Light ahead slider), the room they're in, and turns off rooms it
-- got wrong and rooms that empty
local T = require("t")
local X = require("fixtures")
local mock = require("c4mock")
local SH = require("lib.shadow")
local MD = require("lib.model")

X.project(mock)
mock.clock = os.time({ year = 2026, month = 11, day = 2, hour = 6, min = 0, sec = 0 })
mock.boot()
local plan = X.plan()
mock.api("PUT", "/api/floorplan", { floorplan = plan, base_rev = 0 })
mock.api("PUT", "/api/mode", { mode = "Record" })
X.mornings(mock, 15)

T.eq((mock.api("PUT", "/api/mode", { mode = "Auto" })), 200, "Auto mode on")
T.eq(mock.vars["MODE"], "Auto", "MODE variable")
T.ok(mock.props_updated["Status"]:find("lighting the way ahead", 1, true), "Status says what it does")

local H = X.mornings(mock, 0)
local function weekday() while os.date("*t", mock.clock).wday == 1 or os.date("*t", mock.clock).wday == 7 do H.next_day() end end

-- what the driver has sent since the last call; the lights then do it (their level variable follows)
local function sent()
  local out = {}
  for _, x in ipairs(mock.sent_devices) do
    if x.cmd == "RAMP_TO_LEVEL" or x.cmd == "ON" or x.cmd == "OFF" then
      local lvl = x.cmd == "ON" and 100 or x.cmd == "OFF" and 0 or x.params.LEVEL
      out[#out + 1] = { id = x.id, level = lvl, cmd = x.cmd }
      mock.set_var(x.id, 1001, tostring(lvl))
    end
  end
  mock.sent_devices = {}
  mock.advance(3)   -- tagged as the driver's
  return out
end
local function find(list, id) for _, x in ipairs(list) do if x.id == id then return x end end end

local function sensors_clear() mock.jump(1); S._internal.learn_tick() end

-- 1. a morning: into the landing, its light comes on; into the hall, the kitchen is lit ahead
weekday()
H.at(7, 30)
mock.sent_devices = {}
H.motion(303)
local s = sent()
T.eq(find(s, 204) and find(s, 204).level, 40, "landing light on at its usual level")
H.wait(8); H.motion(301)
s = sent()
T.eq(find(s, 201) and find(s, 201).level, 80, "hall light on as they come in")
T.eq(find(s, 202) and find(s, 202).level, 100, "kitchen lit ahead (daytime path level 100, its usual 100)")
T.eq(find(s, 202).cmd, "RAMP_TO_LEVEL", "a dimmer ramps")
T.eq(mock.vars["PREDICTED_ROOM"], "Kitchen", "PREDICTED_ROOM")
-- they walk into the kitchen: it's already at its usual level, nothing more to send
H.wait(10); H.motion(302)
s = sent()
T.ok(not find(s, 202), "kitchen already lit: nothing sent")
-- the landing empties: its light goes off
H.wait(400)
s = sent()
T.eq(find(s, 204) and find(s, 204).level, 0, "empty landing turned off")
local _, ins = mock.api("GET", "/api/insights")
T.eq(ins.shadow.totals.ahead, 1, "one room lit ahead"); T.eq(ins.shadow.totals.ahead_used, 1, "and walked into")
local kinds = {}
for _, e in ipairs(ins.shadow.recent) do kinds[e.kind] = true end
T.ok(kinds.ahead and kinds.auto_on and kinds.auto_off, "recent decisions include lit ahead, on and off")
-- everyone leaves; everything goes off
for _ = 1, 3 do H.wait(150); H.motion(302); sent() end
H.wait(5); H.motion(301); sent(); H.wait(1500)
sent()
T.eq(S.dev.live[202].level, 0, "kitchen off once empty"); T.eq(S.dev.live[201].level, 0, "hall off once empty")
H.next_day()

-- 2. wrong: into the hall, kitchen lit ahead, then back up the stairs: the kitchen goes off again
weekday()
H.at(7, 30)
H.motion(303); sent()
H.wait(8); H.motion(301)
s = sent()
T.eq(find(s, 202) and find(s, 202).level, 100, "kitchen lit ahead")
H.wait(8); H.motion(303)
s = sent()
T.eq(find(s, 202) and find(s, 202).level, 0, "back upstairs: the kitchen it got wrong goes off")
local _, ins2 = mock.api("GET", "/api/insights")
T.eq(ins2.shadow.totals.ahead_off, 1, "counted as turned off unused")
H.wait(1500); sent()
H.next_day()

-- 3. nobody comes: they stay in the hall, the kitchen goes off after Light Ahead Hold
weekday()
H.at(7, 30)
H.motion(303); sent()
H.wait(8); H.motion(301)
T.ok(find(sent(), 202), "kitchen lit ahead")
for _ = 1, 3 do H.wait(40); H.motion(301) end
s = sent()
T.eq(find(s, 202) and find(s, 202).level, 0, "not reached in 120 s: off")
H.wait(1500); sent()
H.next_day()

-- 4. someone turns the light ahead down themselves: it's theirs, not turned off as wrong
weekday()
H.at(7, 30)
H.motion(303); sent()
H.wait(8); H.motion(301)
T.ok(find(sent(), 202), "kitchen lit ahead")
H.light(202, 30)   -- a person, at the keypad
H.wait(8); H.motion(303)
T.ok(not find(sent(), 202), "a light a person set is left alone")
H.wait(1500)
T.ok(not find(sent(), 202), "still left alone: nobody was in the kitchen, so there's no empty room to turn off")
T.eq(S.dev.live[202].level, 30, "at the level they chose")
H.light(202, 0)
H.next_day()

-- 5. the kitchen's slider at 0: only once someone is in it
plan.rooms[2].ahead = 0
local st5, r5 = mock.api("PUT", "/api/floorplan", { floorplan = plan, base_rev = S.fp.rev })
T.eq(st5, 200, "floorplan with a Light ahead slider saved")
T.eq(S.fp.rooms[2].ahead, 0, "slider kept")
weekday()
H.at(7, 30)
H.motion(303); sent()
H.wait(8); H.motion(301)
s = sent()
T.ok(find(s, 201) and not find(s, 202), "hall on, kitchen not lit ahead")
H.wait(10); H.motion(302)
s = sent()
T.eq(find(s, 202) and find(s, 202).level, 100, "kitchen on once they're in it")
H.wait(1500); sent()
H.next_day()

-- 6. automatic control off in the hall: it's left alone
mock.api("PUT", "/api/control", { room = "hall", on = false })
plan = S.fp
weekday()
H.at(7, 30)
H.motion(303); sent()
H.wait(8); H.motion(301)
s = sent()
T.ok(not find(s, 201), "hall (control off) not switched")
H.wait(1500); sent()
mock.api("PUT", "/api/control", { room = "hall", on = true })
H.next_day()

-- 7. Turn Off Empty Rooms = No
Properties["Turn Off Empty Rooms"] = "No"; OnPropertyChanged("Turn Off Empty Rooms")
T.eq(S.settings.auto.off_empty, false, "setting follows the property")
weekday()
H.at(7, 30)
H.motion(303)
T.ok(find(sent(), 204), "landing on")
H.wait(1500)
T.ok(not find(sent(), 204), "left on once empty")
mock.api("PUT", "/api/learning/settings", { auto = { off_empty = true, ahead_s = 60, path_day = 50 } })
T.eq(Properties["Turn Off Empty Rooms"], "Yes", "property follows the page")
T.eq(Properties["Light Ahead Hold (s)"], "60", "hold property follows the page")
T.eq(Properties["Path Level (Day)"], "50", "day path level property follows the page")
H.next_day()

-- 8. learning goes on: lights the driver turned on that people kept count as wanted (links stay)
local links = MD.links(S.L.model, "wd:morning", "kit")
T.ok(links[1] and links[1].linked, "kitchen light still linked in weekday mornings")
local v = { on = {}, auto = { [5] = 60 }, declined = {} }
T.eq(MD.wanted(v, 5), 60, "a light it set and nobody turned off: wanted at that level")
v.declined[5] = true
T.eq(MD.wanted(v, 5), nil, "turned off again soon after: not wanted")

-- 9. the slider as a chance: 100 lights it at 10%, the middle at 55%, null is the home's setting
T.eq(SH.threshold(nil, 0.6), 0.6, "null: Prediction Confidence")
T.eq(SH.threshold(0, 0.6), nil, "0: never lit ahead")
T.ok(math.abs(SH.threshold(100, 0.6) - 0.1) < 1e-9, "100: 10%")
T.ok(math.abs(SH.threshold(50, 0.6) - 0.55) < 1e-9, "50: 55%")
T.eq(SH.slider(0.6), 44, "the slider position for 60%")
-- a split route: from the hall, 60% kitchen, 30% living room. An eager living room is lit too; a cautious one isn't
local m = MD.new(mock.clock)
for _ = 1, 6 do MD.move(m, "wd:evening", nil, "hall", "kit", 1) end
for _ = 1, 3 do MD.move(m, "wd:evening", nil, "hall", "liv", 1) end
MD.move(m, "wd:evening", nil, "hall", "land", 1)
local function rooms(thr) local out = {} for _, x in ipairs(SH.predict(m, "wd:evening", nil, "hall", 0.6, 10, thr)) do out[#out + 1] = x.room end return table.concat(out, ",") end
T.eq(rooms(function(r) return SH.threshold(nil, 0.6) end), "kit", "home setting: only the kitchen")
T.eq(rooms(function(r) return SH.threshold(r == "liv" and 90 or nil, 0.6) end), "kit,liv", "eager living room: lit too")
T.eq(rooms(function(r) return SH.threshold(r == "kit" and 20 or nil, 0.6) end), "", "cautious kitchen (needs 82%): nothing")
T.eq(rooms(function(r) return SH.threshold(100, 0.6) end), "kit,liv,land", "every room eager: all three")

-- 10. a restart in Auto: still Auto, nothing lit ahead remembered
OnDriverDestroyed()
mock.boot()
T.eq(mock.vars["MODE"], "Auto", "still Auto after a restart")
T.ok(S.L.auto ~= nil and next(S.L.auto.ahead) == nil, "starts with nothing lit ahead")
mock.api("PUT", "/api/mode", { mode = "Shadow" })
T.eq(S.L.auto, nil, "Shadow: Auto's state gone")
T.ok(mock.props_updated["Status"]:find("No lights are switched", 1, true), "Shadow switches nothing")
return T.n
