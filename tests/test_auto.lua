-- Auto mode through the real driver: lights the room ahead (each room's Light ahead slider), the room they're in,
-- turns off rooms it got wrong and rooms that empty (with the warning), holds, pause, the model fallback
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

-- the spec's defaults
local a = S.settings.auto
T.eq(a.path_day, 0, "no path light in the daytime by default"); T.eq(a.ahead_s, 45, "Path Timeout 45 s")
T.eq(a.ramp_s, 2, "ramp 2 s"); T.eq(a.warn_s, 20, "Warning Time 20 s"); T.eq(a.hold_min, 30, "Hold Time 30 min")
T.eq(a.path_switches, false, "switches aren't path lights")
-- these tests are in the mornings: light the path then, and no warning until it's tested
mock.api("PUT", "/api/learning/settings", { auto = { path_day = 100, warn_s = 0 } })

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
      out[#out + 1] = { id = x.id, level = lvl, cmd = x.cmd, time = x.params and x.params.TIME }
      mock.set_var(x.id, 1001, tostring(lvl))
    end
  end
  mock.sent_devices = {}
  mock.advance(3)   -- tagged as the driver's
  return out
end
local function find(list, id) local f for _, x in ipairs(list) do if x.id == id then f = x end end return f end
local function morning() weekday(); H.at(7, 30); mock.sent_devices = {} end
local function done_day() H.wait(1500); sent(); H.next_day() end

-- 1. a morning: into the landing, its light comes on; into the hall, the kitchen is lit ahead
morning()
H.motion(303)
local s = sent()
T.eq(find(s, 204) and find(s, 204).level, 40, "landing light on at its usual level")
T.eq(find(s, 204).time, 2000, "ramped over the Ramp Time")
H.wait(8); H.motion(301)
s = sent()
T.eq(find(s, 201) and find(s, 201).level, 80, "hall light on as they come in")
T.eq(find(s, 202) and find(s, 202).level, 100, "kitchen lit ahead (path level 100, its usual 100)")
T.eq(mock.vars["PREDICTED_ROOM"], "Kitchen", "PREDICTED_ROOM")
H.wait(10); H.motion(302)
T.ok(not find(sent(), 202), "kitchen already lit: nothing sent")
H.wait(400)
s = sent()
T.eq(find(s, 204) and find(s, 204).level, 0, "empty landing turned off")
local _, ins = mock.api("GET", "/api/insights")
T.eq(ins.shadow.totals.ahead, 1, "one room lit ahead"); T.eq(ins.shadow.totals.ahead_used, 1, "and walked into")
for _ = 1, 3 do H.wait(150); H.motion(302); sent() end
H.wait(5); H.motion(301); sent(); H.wait(1500)
sent()
T.eq(S.dev.live[202].level, 0, "kitchen off once empty"); T.eq(S.dev.live[201].level, 0, "hall off once empty")
H.next_day()

-- 2. wrong: into the hall, kitchen lit ahead, then back up the stairs: the kitchen goes off again
morning()
H.motion(303); sent()
H.wait(8); H.motion(301)
T.ok(find(sent(), 202), "kitchen lit ahead")
H.wait(8); H.motion(303)
s = sent()
T.eq(find(s, 202) and find(s, 202).level, 0, "back upstairs: the kitchen it got wrong goes off")
done_day()

-- 3. nobody comes: they stay in the hall, the kitchen goes off after the Path Timeout (45 s)
morning()
H.motion(303); sent()
H.wait(8); H.motion(301)
T.ok(find(sent(), 202), "kitchen lit ahead")
H.wait(20); H.motion(301)
T.ok(not find(sent(), 202), "still waiting")
H.wait(30); H.motion(301)
s = sent()
T.eq(find(s, 202) and find(s, 202).level, 0, "not reached in 45 s: off")
done_day()

-- 4. a person sets the light ahead themselves: theirs, left alone, and the kitchen is on hold
local over = mock.count_event("Override Detected")
morning()
H.motion(303); sent()
H.wait(8); H.motion(301)
T.ok(find(sent(), 202), "kitchen lit ahead")
H.light(202, 30)   -- a person, at the keypad
T.eq(mock.count_event("Override Detected"), over + 1, "Override Detected")
H.wait(8); H.motion(303)
T.ok(not find(sent(), 202), "a light a person set is left alone")
local _, i4 = mock.api("GET", "/api/insights")
T.ok(i4.auto_now.held[1] and i4.auto_now.held[1].name == "Kitchen", "the kitchen is on hold")
T.eq(mock.vars["HELD_ROOMS"], "Kitchen", "HELD_ROOMS variable")
H.wait(1500)
T.ok(not find(sent(), 202), "nobody was in the kitchen: no vacancy, still theirs")
H.light(202, 0)
H.next_day()

-- 5. turned off by hand in an occupied room set to stay dark: held dark until the room is vacant
plan.rooms[1].dark_ends = false
T.eq((mock.api("PUT", "/api/floorplan", { floorplan = plan, base_rev = S.fp.rev })), 200, "the hall stays dark when turned dark by hand")
T.eq(S.fp.rooms[1].dark_ends, false, "kept")
morning()
H.motion(303); sent()
H.wait(8); H.motion(301)
T.ok(find(sent(), 201), "hall on")
H.light(201, 0)   -- they want it dark
H.wait(20); H.motion(301)
T.ok(not find(sent(), 201), "not turned back on")
local function hold_of(i, room) for _, x in ipairs(i.auto_now.held) do if x.room == room then return x end end end
local _, i5 = mock.api("GET", "/api/insights")
T.ok(hold_of(i5, "hall") and hold_of(i5, "hall").why == "dark", "hall held dark")
H.wait(1500); sent()
local _, i5b = mock.api("GET", "/api/insights")
T.ok(not hold_of(i5b, "hall"), "the hold ended when the hall emptied")
H.next_day()

-- 5b. (0.6.20) by default (not a bedroom): turned dark by hand, the hall counts as empty, and the next motion after
-- the Manual Off Delay lights it again
plan.rooms[1].dark_ends = nil
T.eq((mock.api("PUT", "/api/floorplan", { floorplan = plan, base_rev = S.fp.rev })), 200, "back to the default")
morning()
H.motion(303); sent()
H.wait(8); H.motion(301)
T.ok(find(sent(), 201), "hall on")
H.light(201, 0)
H.wait(4)
T.eq(S.L.tracker.occupied.hall, false, "turned dark by hand: the hall counts as empty")
local _, i5c = mock.api("GET", "/api/insights")
T.ok(not hold_of(i5c, "hall"), "and isn't on hold")
H.motion(301)
T.ok(not find(sent(), 201), "motion in the Manual Off Delay: them on the way out")
H.wait(30); H.motion(301)
T.ok(find(sent(), 201), "the next motion turns it on again")
done_day()

-- 6. only what it turned on goes off at a vacancy, unless the room's Vacancy applies to all lights
morning()
H.light(204, 40)   -- someone turns the landing light on before anyone is seen there
H.motion(303); sent()
H.wait(400)
T.ok(not find(sent(), 204), "a light a person turned on is left on")
T.eq(S.dev.live[204].level, 40, "still on")
done_day()
plan.rooms[4].vacancy_all = true
T.eq((mock.api("PUT", "/api/floorplan", { floorplan = plan, base_rev = S.fp.rev })), 200, "Vacancy applies to all lights on the landing")
morning()
H.motion(303); sent()
H.wait(400)
s = sent()
T.eq(find(s, 204) and find(s, 204).level, 0, "now the person's light goes off too")
done_day()

-- 7. the kitchen's slider at 0: only once someone is in it
plan.rooms[2].ahead = 0
T.eq((mock.api("PUT", "/api/floorplan", { floorplan = plan, base_rev = S.fp.rev })), 200, "floorplan with a Light ahead slider saved")
T.eq(S.fp.rooms[2].ahead, 0, "slider kept"); T.eq(S.fp.rooms[4].vacancy_all, true, "vacancy_all kept")
morning()
H.motion(303); sent()
H.wait(8); H.motion(301)
s = sent()
T.ok(find(s, 201) and not find(s, 202), "hall on, kitchen not lit ahead")
H.wait(10); H.motion(302)
sent()
T.eq(S.dev.live[202].level, 100, "kitchen on once they're in it")
done_day()

-- 8. automatic control off in the hall: it's left alone
mock.api("PUT", "/api/control", { room = "hall", on = false })
morning()
H.motion(303); sent()
H.wait(8); H.motion(301)
T.ok(not find(sent(), 201), "hall (control off) not switched")
done_day()
mock.api("PUT", "/api/control", { room = "hall", on = true })

-- 9. the warning: dim to half for the Warning Time, then off; motion during it brings them back
mock.api("PUT", "/api/learning/settings", { auto = { warn_s = 20 } })
T.eq(Properties["Warning Time (s)"], "20", "property follows the page")
morning()
H.motion(303); sent()
H.wait(400)
s = sent()
T.eq(find(s, 204) and find(s, 204).level, 20, "landing dimmed to half")
H.wait(10); H.motion(303)
s = sent()
T.eq(find(s, 204) and find(s, 204).level, 40, "motion during the warning: back as it was")
T.eq(S.L.auto.boost.land, 1, "and the landing waits longer next time")
H.wait(400)
T.ok(not find(sent(), 204), "not yet: its timer is longer now")
H.wait(600)
s = sent()
T.eq(find(s, 204) and find(s, 204).level, 20, "dimmed again")
H.wait(25)
s = sent()
T.eq(find(s, 204) and find(s, 204).level, 0, "then off")
T.eq(S.L.auto.boost.land, nil, "back to its usual timer")
done_day()
mock.api("PUT", "/api/learning/settings", { auto = { warn_s = 0 } })

-- 9b. Manual Off Delay (0.4.8): turned dark by hand and walked out; motion on the way out doesn't bring it back,
-- the next visit does
T.eq(S.settings.auto.quiet_s, 10, "Manual Off Delay 10 s by default")
T.eq(Properties["Manual Off Delay (s)"], "10", "property")
local function hold_in(room) local _, i = mock.api("GET", "/api/insights"); for _, x in ipairs(i.auto_now.held) do if x.room == room then return x end end end
morning()
H.motion(303); sent()
H.wait(8); H.motion(301)
T.ok(find(sent(), 201), "hall on")
H.light(201, 0)                     -- off at the switch on the way out (3 s to tag it)...
H.motion(303)                       -- ...and up the stairs
T.eq(S.L.tracker.occupied.hall, false, "they left the hall dark: that visit is over")
T.ok(not hold_in("hall"), "and no hold on it")
mock.set_var(301, 1000, "0"); mock.advance(1)   -- the hall sensor catches them in the doorway
T.ok(not find(sent(), 201), "not turned back on in the delay")
T.eq(S.L.tracker.occupied.hall, false, "and not a new visit")
mock.set_var(301, 1000, "1")
local found = false
for _, e in ipairs(S.L.shadow.recent) do if (e.kind == "walked_out" or e.kind == "dark_end") and e.room == "hall" then found = true end end
T.ok(found, "reported in the latest decisions")
H.wait(40); H.motion(301)
s = sent()
T.eq(find(s, 201) and find(s, 201).level, 80, "back later: a new visit, the hall light on")
done_day()

-- the same, a light turned off during the warning: motion before it's tagged doesn't bring the others back
mock.api("PUT", "/api/learning/settings", { auto = { warn_s = 20 } })
morning()
H.motion(303); sent()
H.wait(400)
s = sent()
T.eq(find(s, 204) and find(s, 204).level, 20, "landing dimmed for the warning")
mock.set_var(204, 1001, "0")        -- turned off by hand...
mock.set_var(303, 1000, "0")        -- ...with motion straight after, before the change is tagged
mock.advance(1)
T.ok(not find(sent(), 204), "not brought back")
mock.set_var(303, 1000, "1")
done_day()
mock.api("PUT", "/api/learning/settings", { auto = { warn_s = 0 } })

-- 0: as before 0.4.8, the hall stays held dark until it's empty
mock.api("PUT", "/api/learning/settings", { auto = { quiet_s = 0 } })
T.eq(Properties["Manual Off Delay (s)"], "0", "property follows the page")
morning()
H.motion(303); sent()
H.wait(8); H.motion(301); sent()
H.light(201, 0)
H.motion(303)
T.eq(S.L.tracker.occupied.hall, true, "delay off: the hall stays occupied")
H.wait(40); H.motion(301)
T.ok(not find(sent(), 201), "and held dark")
T.ok(hold_in("hall") and hold_in("hall").why == "dark", "held dark")
done_day()
T.eq((mock.api("PUT", "/api/learning/settings", { auto = { quiet_s = 121 } })), 400, "over 120 s: out of range")
Properties["Manual Off Delay (s)"] = "5"; OnPropertyChanged("Manual Off Delay (s)")
T.eq(S.settings.auto.quiet_s, 5, "settings follow the property")
mock.api("PUT", "/api/learning/settings", { auto = { quiet_s = 10 } })

-- 10. pause: nothing switched; a timed pause runs out by itself
local paused = mock.count_event("Automation Paused")
morning()
ExecuteCommand("PAUSE_AUTOMATION", { Minutes = "20" })
T.eq(mock.count_event("Automation Paused"), paused + 1, "Automation Paused")
T.eq(mock.vars["AUTOMATION_PAUSED"], "1", "AUTOMATION_PAUSED variable")
T.ok(Properties["Automation"]:find("Paused until", 1, true), "Automation property")
T.eq(TestCondition("AUTOMATION_PAUSED", { VALUE = "True" }), true, "conditional")
H.motion(303)
T.ok(#sent() == 0, "paused: nothing switched")
done_day()
T.eq(S.paused(), false, "the 20-minute pause ran out")
T.eq(mock.count_event("Automation Resumed"), 1, "Automation Resumed")
local _, ip = mock.api("PUT", "/api/auto/pause", { minutes = 0 })
T.eq(ip.auto_now.paused, true, "paused from the page, until resumed")
OnDriverDestroyed(); mock.boot()
T.eq(S.paused(), true, "still paused after a restart")
mock.api("PUT", "/api/auto/pause", { resume = true })
T.eq(S.paused(), false, "resumed")

-- 11. learning goes on: lights the driver turned on that people kept count as wanted (links stay)
local links = MD.links(S.L.model, "wd:morning", "kit")
T.ok(links[1] and links[1].linked, "kitchen light still linked in weekday mornings")
local v = { on = {}, auto = { [5] = 60 }, declined = {} }
T.eq(MD.wanted(v, 5), 60, "a light it set and nobody turned off: wanted at that level")
v.declined[5] = true
T.eq(MD.wanted(v, 5), nil, "turned off again soon after: not wanted")

-- 12. the slider as a chance: 100 lights it at 10%, the middle at 55%, null is the home's setting
T.eq(SH.threshold(nil, 0.6), 0.6, "null: Prediction Confidence")
T.eq(SH.threshold(0, 0.6), nil, "0: never lit ahead")
T.ok(math.abs(SH.threshold(100, 0.6) - 0.1) < 1e-9, "100: 10%")
T.ok(math.abs(SH.threshold(50, 0.6) - 0.55) < 1e-9, "50: 55%")
T.eq(SH.slider(0.6), 44, "the slider position for 60%")
local m = MD.new(mock.clock)
for _ = 1, 6 do MD.move(m, "wd:evening", nil, "hall", "kit", 1) end
for _ = 1, 3 do MD.move(m, "wd:evening", nil, "hall", "liv", 1) end
MD.move(m, "wd:evening", nil, "hall", "land", 1)
local function rooms(thr) local out = {} for _, x in ipairs(SH.predict(m, "wd:evening", nil, "hall", 0.6, 10, thr)) do out[#out + 1] = x.room end return table.concat(out, ",") end
T.eq(rooms(function() return SH.threshold(nil, 0.6) end), "kit", "home setting: only the kitchen")
T.eq(rooms(function(r) return SH.threshold(r == "liv" and 90 or nil, 0.6) end), "kit,liv", "eager living room: lit too")
T.eq(rooms(function(r) return SH.threshold(r == "kit" and 20 or nil, 0.6) end), "", "cautious kitchen (needs 82%): nothing")
T.eq(rooms(function() return SH.threshold(100, 0.6) end), "kit,liv,land", "every room eager: all three")

-- 13. the rate limit: a second command within 2 s waits, and only the last one goes
mock.sent_devices = {}
S.auto_send(201, 50); S.auto_send(201, 60); S.auto_send(201, 70)
T.eq(#mock.sent_devices, 1, "one sent at once")
mock.advance(3)
T.eq(#mock.sent_devices, 2, "one more after 2 s")
T.eq(mock.sent_devices[2].params.LEVEL, 70, "the last level asked for")
sent()

-- 14. a restart in Auto: still Auto. With the model unreadable: records only, touches no lights
OnDriverDestroyed()
mock.boot()
T.eq(mock.vars["MODE"], "Auto", "still Auto after a restart")
T.ok(S.L.auto ~= nil and next(S.L.auto.ahead) == nil, "starts with nothing lit ahead")
OnDriverDestroyed()
mock.persist["model"] = "{broken"; mock.files["model.json"] = "{broken"
mock.boot()
T.ok(Properties["Status"]:find("couldn't be read", 1, true), "Status says why: " .. Properties["Status"])
morning()
H.motion(303)
T.ok(#sent() == 0, "no lights switched")
local _, iu = mock.api("GET", "/api/insights")
T.eq(iu.auto_now.unreadable, true, "the page knows")
ExecuteCommand("FORGET_ALL_LEARNING", { Confirm = "FORGET" })
T.ok(Properties["Status"]:find("lighting the way ahead", 1, true), "a new model: Auto runs again")
-- nothing learned yet: into the landing, it stays dark, and the Shadow report's recent list says why
H.wait(1500); sent()
H.motion(303)
T.ok(#sent() == 0, "nothing linked: no light turned on")
local _, idk = mock.api("GET", "/api/insights")
local dk
for _, e in ipairs(idk.shadow.recent) do if e.kind == "dark" and e.room == "Landing" then dk = e end end
T.ok(dk and dk.why:find("no light is linked to it for Weekday morning yet", 1, true), "stayed dark, and why: " .. tostring(dk and dk.why))
-- more motion there, the same visit: said once (A.enter already did)
local function darks(room) local n = 0; for _, e in ipairs(S.L.shadow.recent) do if e.kind == "dark" and e.room == room then n = n + 1 end end return n end
H.wait(20); H.motion(303)
T.eq(darks("land"), 1, "the same visit: no second entry")
-- a visit that began without a decision about the dark (say, its lights were on then): the first motion says why
S.L.dark_noted = {}
H.wait(20); H.motion(303)
T.eq(darks("land"), 2, "motion in an occupied dark room: stayed dark")
local last = S.L.shadow.recent[#S.L.shadow.recent]
T.ok(last.why:find("counted as occupied since", 1, true) and last.why:find("no light is linked", 1, true), "why: " .. last.why)
H.wait(20); H.motion(303)
T.eq(darks("land"), 2, "once a visit")
-- the "stayed dark" entry is in the Insights event list too
local function in_log(what, name) local _, i = mock.api("GET", "/api/insights"); for _, e in ipairs(i.recent) do if e.what == what and e.name == name then return e end end end
local dl = in_log("stayed dark", "Landing")
T.ok(dl and dl.why:find("no light is linked", 1, true) and dl.who == "driver", "stayed dark in the event list")
-- a light a person turned on there, then everyone leaves: it stays on, and says why
H.light(204, 50)
S.L.auto.mine[204] = nil   -- (the driver lit it earlier in this test: now it's only the person's)
S.fp.rooms[4].vacancy_all = false   -- (set above: then every light there goes off)
T.eq(S.L.tracker.occupied.land, true, "(still in the landing)")
for _ = 1, 4 do H.wait(600) end; sent()
T.eq(S.L.tracker.occupied.land, false, "(the landing is empty)")
local so = in_log("stayed on", "Landing")
T.ok(so and so.why:find("Landing Light left on: it wasn't turned on by this driver", 1, true), "stayed on, and why: " .. tostring(so and so.why))
local _, iso = mock.api("GET", "/api/insights")
local dec
for _, e in ipairs(iso.shadow.recent) do if e.kind == "stayed_on" then dec = e end end
T.ok(dec and dec.room == "Landing", "and in the latest decisions")
mock.api("PUT", "/api/mode", { mode = "Shadow" })
T.eq(S.L.auto, nil, "Shadow: Auto's state gone")
T.ok(mock.props_updated["Status"]:find("No lights are switched", 1, true), "Shadow switches nothing")
return T.n
