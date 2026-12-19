-- Levels set by hand (0.6.3): a light's level in a room at a time of day, in place of the learned one
local T = require("t")
local X = require("fixtures")
local mock = require("c4mock")

X.project(mock)
mock.clock = os.time({ year = 2026, month = 11, day = 2, hour = 6, min = 0, sec = 0 })
mock.boot()
mock.api("PUT", "/api/floorplan", { floorplan = X.plan(), base_rev = 0 })
mock.api("PUT", "/api/mode", { mode = "Record" })
X.mornings(mock, 15)
mock.api("PUT", "/api/learning/settings", { auto = { warn_s = 0 } })
mock.api("PUT", "/api/mode", { mode = "Auto" })
local H = X.mornings(mock, 0)
local function weekday() while os.date("*t", mock.clock).wday == 1 or os.date("*t", mock.clock).wday == 7 do H.next_day() end end
local function landing_on()
  weekday(); H.at(7, 30); mock.sent_devices = {}
  H.motion(303)
  local lv
  for _, x in ipairs(mock.sent_devices) do if x.id == 204 and x.cmd == "RAMP_TO_LEVEL" then lv = x.params.LEVEL; mock.set_var(204, 1001, tostring(lv)) end end
  mock.advance(3)   -- (light changes are tagged a moment after they happen: before the visit ends, as on a controller)
  H.wait(1500); mock.set_var(204, 1001, "0"); H.next_day()
  return lv
end
local function link(room, light, band)
  local _, i = mock.api("GET", "/api/insights")
  for _, r in ipairs(i.rooms) do if r.id == room then for _, x in ipairs(r.links) do if x.light == light and x.band == band then return x end end end end
end

do -- each time of day comes with its hours (shown beside the picker)
  local _, i = mock.api("GET", "/api/insights")
  local h = {}
  for _, b in ipairs(i.bands) do h[b.key] = b end
  T.eq(h["wd:afternoon"].from, 12, "weekday afternoon from 12"); T.eq(h["wd:afternoon"].to, 17, "to 17")
  T.eq(h["we:late"].from, 22, "weekend late from 22"); T.eq(h["we:late"].to, 24, "to midnight")
end
T.eq(landing_on(), 40, "learned: the landing light at 40%")
local x = link("land", 204, "wd:morning")
T.eq(x.level, 40, "the learned level shows"); T.eq(x.set, nil, "nothing set")

-- set by hand for weekday mornings
local st = mock.api("PUT", "/api/levels", { room = "land", light = 204, band = "wd:morning", level = 70 })
T.eq(st, 200, "level set")
x = link("land", 204, "wd:morning")
T.eq(x.set, 70, "the set level shows"); T.ok(x.level ~= nil, "with the learned level beside it")
T.eq(landing_on(), 70, "Auto turns it on at the level set")
for _ = 1, 6 do landing_on() end
T.eq(link("land", 204, "wd:morning").level, 40, "the learned level isn't moved by the level set")
-- (another time of day keeps its learned level)
T.eq(link("land", 204, "we:morning") and link("land", 204, "we:morning").set, nil, "weekends: not set")

-- checked
T.eq((mock.api("PUT", "/api/levels", { room = "nowhere", light = 204, band = "wd:morning", level = 50 })), 400, "an unknown room")
T.eq((mock.api("PUT", "/api/levels", { room = "land", light = 204, band = "wd:never", level = 50 })), 400, "an unknown time of day")
T.eq((mock.api("PUT", "/api/levels", { room = "land", light = 204, band = "wd:morning", level = -1 })), 400, "nor under 0%")
T.eq((mock.api("PUT", "/api/levels", { room = "land", light = 204, band = "wd:morning", level = 101 })), 400, "nor over 100%")

-- kept through a restart (settings: persist + settings.json)
OnDriverDestroyed()
mock.boot()
T.eq(link("land", 204, "wd:morning").set, 70, "kept after a restart")

-- 0%: kept off there then (0.6.5), without losing its link
T.eq((mock.api("PUT", "/api/levels", { room = "land", light = 204, band = "wd:morning", level = 0 })), 200, "0% set")
T.eq(link("land", 204, "wd:morning").set, 0, "0% shows")
local before = link("land", 204, "wd:morning").n
for _ = 1, 6 do T.eq(landing_on(), nil, "kept off at 0%") end
x = link("land", 204, "wd:morning")
T.ok(x.linked, "still linked after visits kept dark at 0%")
T.ok(x.n <= before + 0.01, "those visits aren't counted against it")
do
  local _, i = mock.api("GET", "/api/insights")
  local why
  for _, e in ipairs(i.recent) do if e.what == "stayed dark" and e.name == "Landing" then why = why or e.why end end
  T.ok(why and why:find("set to 0%", 1, true), "stayed dark says it's set to 0%: " .. tostring(why))
end

-- back to learned
mock.api("PUT", "/api/levels", { room = "land", light = 204, band = "wd:morning" })
T.eq(link("land", 204, "wd:morning").set, nil, "back to learned")
T.eq(S.settings.levels["land|204"], nil, "nothing left stored for it")
local lv = landing_on()
T.ok(lv and lv ~= 70, "learned level again: " .. tostring(lv))

-- the learning report shows both
mock.api("PUT", "/api/levels", { room = "land", light = 204, band = "wd:morning", level = 55 })
local found
for _, l in ipairs(S.report()) do if l:find('"room":"land"', 1, true) and l:find('"links"', 1, true) then found = l end end
T.ok(found and found:find('"set":55', 1, true), "the report shows the level set")
-- one level at every time of day (0.6.12)
T.eq((mock.api("PUT", "/api/levels", { room = "land", light = 204, band = "wd:morning", level = 65, all = true })), 200, "a level for every time of day")
do
  local _, i = mock.api("GET", "/api/insights")
  for _, b in ipairs(i.bands) do
    local x = link("land", 204, b.key)
    if x then T.eq(x.set, 65, "65% at " .. b.key) end
  end
end
T.eq(landing_on(), 65, "Auto uses it")
mock.api("PUT", "/api/levels", { room = "land", light = 204, band = "wd:morning", all = true })
T.eq(link("land", 204, "wd:morning").set, nil, "all back to learned")

-- a level set links the light: Auto turns it on where nothing was learned yet (0.6.13). Weekend mornings: never learned.
local function weekend_on()
  while os.date("*t", mock.clock).wday ~= 7 do H.next_day() end
  H.at(7, 30); mock.sent_devices = {}
  H.motion(303)
  local lv
  for _, x in ipairs(mock.sent_devices) do if x.id == 204 and x.cmd == "RAMP_TO_LEVEL" then lv = x.params.LEVEL; mock.set_var(204, 1001, tostring(lv)) end end
  mock.advance(3)
  H.wait(1500); mock.set_var(204, 1001, "0"); H.next_day()
  return lv
end
x = link("land", 204, "we:morning")
T.ok(x, "listed even with nothing learned (0.6.15), so a level can be set")
T.eq(x.n, 0, "nothing learned for weekend mornings"); T.eq(x.linked, false, "not linked"); T.eq(x.set, nil, "nothing set")
T.eq(link("hall", 204, "we:morning"), nil, "only in the rooms it's placed in")
T.eq(weekend_on(), nil, "so it stays dark")
mock.api("PUT", "/api/levels", { room = "land", light = 204, band = "we:morning", level = 45 })
x = link("land", 204, "we:morning")
T.ok(x and x.linked, "the level set links it"); T.eq(x.learned, false, "not learned"); T.eq(x.set, 45, "at 45%")
T.eq(weekend_on(), 45, "Auto turns it on at the level set")
mock.api("PUT", "/api/levels", { room = "land", light = 204, band = "we:morning", level = 0 })
T.eq(weekend_on(), nil, "0% keeps it off")
mock.api("PUT", "/api/levels", { room = "land", light = 204, band = "we:morning" })
x = link("land", 204, "we:morning")
T.ok(not x or x.learned ~= false or not x.linked, "back to learned: linked only if it was learned")

return T.n
