-- Auto mode's room rules (lib/auto.lua) with a stand-in driver: night mode, after dark, each room's Automation,
-- the 60 s guard, switches, holds; and sunrise / sunset (lib/sun.lua)
local T = require("t")
local AU = require("lib.auto")
local MD = require("lib.model")
local SUN = require("lib.sun")

-- a model: in band "b", the bedroom's light 1 (dimmer, 60%) and the garden's light 2 are used on every visit;
-- from the hall people go to the bedroom or the garden
local m = MD.new(0)
for _ = 1, 10 do
  MD.leave(m, "b", "bed", { t0 = 0, last = 10, on = { [1] = 60 }, before = {}, lights = { 1 } }, 1)
  MD.leave(m, "b", "garden", { t0 = 0, last = 10, on = { [2] = 100 }, before = {}, lights = { 2 } }, 1)
  MD.leave(m, "b", "study", { t0 = 0, last = 10, on = { [3] = 100 }, before = {}, lights = { 3 } }, 1)
end

local function setup(rooms, o)
  o = o or {}
  local E = { sent = {}, levels = {}, occ = {}, ages = {}, night = o.night or false, dark = o.dark ~= false, paused = false, switches = o.switches or {} }
  local env = {
    send = function(l, lv) E.sent[#E.sent + 1] = { l = l, lv = lv }; E.levels[l] = lv end,
    level = function(l) return E.levels[l] or 0 end,
    occupied = function(r) return E.occ[r] == true end,
    rooms_of = function(l) return ({ [1] = { "bed" }, [2] = { "garden" }, [3] = { "study" } })[l] end,
    room_lights = function(r) return ({ bed = { 1 }, garden = { 2 }, study = { 3, 4 } })[r] end,
    room = function(r) return AU.room_policy(rooms[r]) end,
    paused = function() return E.paused end,
    night_band = function() return E.night end,
    dark = function() return E.dark end,
    motion_age = function(r) return E.ages[r] end,
    skip_path = function(l) return E.switches[l] == true end,
    is_switch = function(l) return E.switches[l] == true end,
    path_s = 45, hold_s = 1800, warn_s = o.warn_s or 0, off_empty = true, quiet_s = 10,
    override = function(r) E.over = r end, count = function() end, note = function() end,
  }
  local ctx = { band = function() return "b" end, path_level = function() return 40 end, levels = E.levels,
    occupied = function(r) return E.occ[r] == true end }
  return AU.new(), env, ctx, E
end
local function last(E, l) local x for _, s in ipairs(E.sent) do if s.l == l then x = s end end return x and x.lv end
local pending = { from = "hall", rooms = { { room = "bed", p = 0.5 }, { room = "garden", p = 0.4 }, { room = "study", p = 0.1 } } }

-- defaults: bedrooms are night mode rooms, outside rooms only after dark
local P = AU.room_policy({ type = "bedroom" })
T.eq(P.night, true, "a bedroom is a night mode room"); T.eq(P.after_dark, false, "not after dark only")
T.eq(AU.room_policy({ type = "outside" }).after_dark, true, "an outside room is after dark only")
T.eq(AU.room_policy({ type = "bedroom", night = false }).night, false, "unless set")
T.eq(AU.room_policy({ automation = "bogus" }).automation, "full", "Automation defaults to Full")

local rooms = { bed = { type = "bedroom" }, garden = { type = "outside" }, study = { type = "other" } }

-- night mode at night: lit ahead at the path level, but no automatic on once they're in
local st, env, ctx, E = setup(rooms, { night = true })
AU.move(st, env, m, ctx, "hall", pending, 100)
T.eq(last(E, 1), 40, "bedroom lit ahead at the path level")
E.occ.bed = true
AU.enter(st, env, m, ctx, "bed", 110)
T.eq(last(E, 1), 40, "night: not raised to its usual level")
-- in the daytime it would be
st, env, ctx, E = setup(rooms, { night = false })
E.occ.bed = true
AU.enter(st, env, m, ctx, "bed", 110)
T.eq(last(E, 1), 60, "day: on at its usual level")

-- night mode: a light a person turned on isn't turned off at a vacancy, even with Vacancy applies to all lights
st, env, ctx, E = setup({ bed = { type = "bedroom", vacancy_all = true }, study = { vacancy_all = true } })
E.levels[1], E.levels[3] = 50, 50   -- (people turned them on)
E.ages.bed, E.ages.study = 300, 300
AU.leave(st, env, ctx, "bed", { lights = { 1 } }, 400)
AU.leave(st, env, ctx, "study", { lights = { 3 } }, 400)
T.eq(last(E, 1), nil, "bedroom: the person's light is left on")
T.eq(last(E, 3), 0, "study (not night mode): Vacancy applies to all lights turns it off")

-- after dark only: the garden isn't lit in daylight
st, env, ctx, E = setup(rooms, { dark = false })
AU.move(st, env, m, ctx, "hall", pending, 100)
T.eq(last(E, 2), nil, "garden not lit ahead in daylight")
st, env, ctx, E = setup(rooms, { dark = true })
AU.move(st, env, m, ctx, "hall", pending, 100)
T.eq(last(E, 2), 40, "garden lit ahead after dark")

-- each room's Automation
for _, case in ipairs({ { "full", true, true }, { "off_only", false, true }, { "on_only", true, false }, { "none", false, false } }) do
  st, env, ctx, E = setup({ study = { automation = case[1] } })
  E.occ.study = true
  AU.enter(st, env, m, ctx, "study", 100)
  T.eq(last(E, 3) == 100, case[2], case[1] .. ": turned on")
  E.levels[3] = 100; st.mine[3] = true; E.occ.study = false; E.ages.study = 300
  AU.leave(st, env, ctx, "study", { lights = { 3 } }, 400)
  T.eq(last(E, 3) == 0, case[3], case[1] .. ": turned off")
end

-- never off with motion in the last 60 s
st, env, ctx, E = setup(rooms)
E.levels[3] = 100; st.mine[3] = true; E.ages.study = 30
AU.leave(st, env, ctx, "study", { lights = { 3 } }, 400)
T.eq(last(E, 3), nil, "motion 30 s ago: left on")

-- switches: not path lights unless allowed, and they stay on (can't dim) through the warning
st, env, ctx, E = setup(rooms, { switches = { [3] = true }, warn_s = 20 })
AU.move(st, env, m, ctx, "hall", pending, 100)
T.eq(last(E, 3), nil, "a switch isn't lit ahead")
E.levels[3] = 100; st.mine[3] = true; E.ages.study = 300
AU.leave(st, env, ctx, "study", { lights = { 3 } }, 400)
T.eq(last(E, 3), nil, "no dim for a switch")
AU.tick(st, env, ctx, 421)
T.eq(last(E, 3), 0, "off after the warning")

-- holds: a person's change holds the room for the Hold Time; then it runs again
st, env, ctx, E = setup(rooms)
E.occ.study = true
AU.touched(st, env, 3, 70, "person", 100)
T.eq(E.over, "study", "Override Detected for the study")
T.eq(st.hold.study.why, "changed", "held after a change")
AU.enter(st, env, m, ctx, "study", 200)
T.eq(last(E, 3), nil, "on hold: nothing turned on")
T.eq(AU.held(st, "study", 100 + 1801), false, "the hold ends after 30 minutes")
rooms.study.dark_ends = false   -- (Turned dark by hand: stay dark until empty)
AU.touched(st, env, 3, 0, "person", 3000)
T.eq(st.hold.study.why, "dark", "off by hand in an occupied room: held dark")
T.eq(AU.held(st, "study", 3000 + 99999), true, "until the room is vacant, however long")
AU.leave(st, env, ctx, "study", { lights = { 3 } }, 99999)
T.eq(st.hold.study, nil, "vacant: the hold is over")
AU.touched(st, env, 3, 50, "scene", 100000)
T.eq(st.hold.study, nil, "a scene's change is no hold")

-- turned dark by hand (0.6.20): rooms other than bedrooms end the visit; bedrooms stay dark until empty
rooms.study.dark_ends = nil
T.eq(AU.room_policy(rooms.study).dark_ends, true, "a study: lights back on at the next motion")
T.eq(AU.room_policy(rooms.bed).dark_ends, false, "a bedroom: stays dark")
T.eq(AU.room_policy({ type = "bedroom", dark_ends = true }).dark_ends, true, "unless set")
st, env, ctx, E = setup(rooms)
E.occ.study = true; E.levels[4] = 60
local ends = AU.touched(st, env, 3, 0, "person", 100)
T.eq(#ends, 0, "another light still on: not dark, no end"); T.eq(st.hold.study.why, "dark", "held dark as before")
st, env, ctx, E = setup(rooms)
E.occ.study = true
ends = AU.touched(st, env, 3, 0, "person", 100)
T.eq(ends[1], "study", "every light off: the visit ends"); T.eq(st.hold.study, nil, "no hold")
E.occ.bed = true
ends = AU.touched(st, env, 1, 0, "person", 100)
T.eq(#ends, 0, "a bedroom doesn't end"); T.eq(st.hold.bed.why, "dark", "held dark until empty")

-- pause: nothing on or off
st, env, ctx, E = setup(rooms)
E.paused = true
AU.move(st, env, m, ctx, "hall", pending, 100)
E.occ.study = true
AU.enter(st, env, m, ctx, "study", 100)
T.eq(#E.sent, 0, "paused: nothing sent")

-- why no light was turned on (env.why, for the log)
local function why_of(rs, o, prep)
  local st2, env2, ctx2, E2 = setup(rs, o)
  local got
  env2.why = function(r, reason) got = reason end
  if prep then prep(st2, env2, ctx2, E2) end
  return function(room, t) got = nil; AU.enter(st2, env2, m, ctx2, room, t or 100); return got end, E2
end
local enter = why_of(rooms, nil, function(_, _, _, E2) E2.paused = true end)
T.eq(enter("study"), "automation is paused", "why: paused")
enter = why_of(rooms, nil, function(_, _, c) c.held = function() return true end end)
T.eq(enter("study"), "automatic control is off for this room", "why: control off")
enter = why_of({ study = { automation = "off_only" } })
T.eq(enter("study"), "its Automation is set to off_only", "why: the room's Automation")
enter = why_of(rooms, { dark = false })
T.eq(enter("garden"), "after dark only, and it isn't dark", "why: daylight")
enter = why_of(rooms, { night = true })
T.eq(enter("bed"), "night mode room, at night", "why: night mode")
enter = why_of(rooms, nil, function(s2, e2) AU.touched(s2, e2, 3, 70, "person", 50) end)
T.ok(enter("study"):find("on hold", 1, true), "why: on hold")
enter = why_of(rooms)
T.eq(enter("hall"), "unlinked", "why: nothing linked in the hall")
local E3
enter, E3 = why_of(rooms)
E3.levels[3] = 100
T.eq(enter("study"), "its linked lights are already on", "why: already on")
enter = why_of(rooms)
T.eq(enter("study"), nil, "turned on: no why")

-- why lights stayed on in an empty room (env.why_on)
local function on_of(rs, o, prep)
  local st2, env2, ctx2, E2 = setup(rs, o)
  local got
  env2.why_on = function(r, reason, t, lights) got = { reason = reason, lights = lights } end
  if prep then prep(st2, env2, ctx2, E2) end
  return function(room, lights, t) got = nil; AU.leave(st2, env2, ctx2, room, { lights = lights }, t or 400); return got end, E2, st2, env2, ctx2
end
local leave, E4 = on_of(rooms, nil, function(_, _, _, E2) E2.paused = true; E2.levels[3] = 100 end)
T.eq(leave("study", { 3 }).reason, "automation is paused", "stayed on: paused")
leave = on_of(rooms, nil, function(_, _, _, E2) E2.levels[3] = 100; E2.ages.study = 20 end)
T.ok(leave("study", { 3 }).reason:find("motion there 20 s ago", 1, true), "stayed on: motion just now")
leave = on_of({ study = { automation = "on_only" } }, nil, function(_, _, _, E2) E2.levels[3] = 100; E2.ages.study = 300 end)
T.eq(leave("study", { 3 }).reason, "its Automation is set to on_only", "stayed on: the room's Automation")
leave = on_of(rooms, nil, function(_, _, _, E2) E2.levels[3] = 100; E2.ages.study = 300 end)
local g = leave("study", { 3 })
T.eq(g.reason, "lights", "stayed on: by light"); T.eq(g.lights[1].why, "not_mine", "a person's light")
leave = on_of(rooms, nil, function(s2, _, _, E2) E2.levels[3] = 100; s2.mine[3] = true; E2.ages.study = 300 end)
T.eq(leave("study", { 3 }), nil, "its own light goes off: nothing to say")
leave = on_of(rooms, nil, function(_, _, _, E2) E2.ages.study = 300 end)
T.eq(leave("study", { 3 }), nil, "dark already: nothing to say")
-- after the warning, automation paused meanwhile: stayed on
local _, E5, st5, env5, ctx5 = on_of(rooms, { warn_s = 20 }, function(s2, _, _, E2) E2.levels[3] = 100; s2.mine[3] = true; E2.ages.study = 300 end)
local got5
env5.why_on = function(r, reason) got5 = reason end
AU.leave(st5, env5, ctx5, "study", { lights = { 3 } }, 400)
E5.paused = true
AU.tick(st5, env5, ctx5, 421)
T.eq(got5, "after the warning: automation is paused", "stayed on after the warning")

-- sunrise and sunset: London on midsummer's day, about 03:43 and 20:21 UTC; Sydney in December
local r, s = SUN.times(os.time({ year = 2026, month = 6, day = 21, hour = 12 }), 51.5, -0.13)
local function hm(x) local d = os.date("!*t", x); return d.hour * 60 + d.min end
T.ok(math.abs(hm(r) - (3 * 60 + 43)) <= 3, "London sunrise " .. os.date("!%H:%M", r))
T.ok(math.abs(hm(s) - (20 * 60 + 21)) <= 3, "London sunset " .. os.date("!%H:%M", s))
T.eq(SUN.dark(r + 3600, 51.5, -0.13), false, "an hour after sunrise: light")
T.eq(SUN.dark(s + 3600, 51.5, -0.13), true, "an hour after sunset: dark")
T.eq(SUN.dark(r - 600, 51.5, -0.13), true, "just before sunrise: dark")
local sr = SUN.times(os.time({ year = 2026, month = 12, day = 2, hour = 0 }), -33.87, 151.21)
T.ok(math.abs(hm(sr) - (18 * 60 + 37)) <= 4, "Sydney sunrise (UTC) " .. os.date("!%H:%M", sr))
T.eq(SUN.times(os.time({ year = 2026, month = 6, day = 21, hour = 12 }), 78.2, 15.6), "day", "Svalbard in June: no sunset")
return T.n
