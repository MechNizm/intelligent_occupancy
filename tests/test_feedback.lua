-- Feedback on Auto mode (0.5.0) through the real driver: its actions are listed (only in Auto mode), scored from
-- Composer and from the Feedback button's page, with its own guesses; misses reported; kept across a restart;
-- an unreadable copy isn't saved over; Touchscreen Feedback; the Feedback button; the backup; and the Floorplan tab
local T = require("t")
local X = require("fixtures")
local mock = require("c4mock")
local J = require("lib.json")
local PL = require("lib.pagelink")
local FB = require("lib.feedback")

X.project(mock)
mock.clock = os.time({ year = 2026, month = 11, day = 2, hour = 6, min = 0, sec = 0 })
mock.boot()
mock.api("PUT", "/api/floorplan", { floorplan = X.plan(), base_rev = 0 })
mock.api("PUT", "/api/mode", { mode = "Record" })
X.mornings(mock, 15)
mock.api("PUT", "/api/learning/settings", { auto = { path_day = 100, warn_s = 0 } })
local H = X.mornings(mock, 0)
local function weekday() while os.date("*t", mock.clock).wday == 1 or os.date("*t", mock.clock).wday == 7 do H.next_day() end end
local function sent()
  for _, x in ipairs(mock.sent_devices) do
    if x.cmd == "RAMP_TO_LEVEL" or x.cmd == "ON" or x.cmd == "OFF" then
      mock.set_var(x.id, 1001, tostring(x.cmd == "ON" and 100 or x.cmd == "OFF" and 0 or x.params.LEVEL))
    end
  end
  mock.sent_devices = {}
  mock.advance(3)
end

-- Shadow mode: nothing listed (it switches nothing)
mock.api("PUT", "/api/mode", { mode = "Shadow" })
weekday(); H.at(7, 30); H.motion(303); sent(); H.wait(8); H.motion(301); sent()
local st, f = mock.api("GET", "/api/feedback")
T.eq(st, 200, "GET /api/feedback"); T.eq(#f.items, 0, "Shadow mode: nothing listed"); T.eq(f.auto, false, "not in Auto")
H.wait(1500); sent(); H.next_day()

-- Auto: into the landing (its light on), the hall (on, and the kitchen lit ahead), then back up: kitchen off again
T.eq((mock.api("PUT", "/api/mode", { mode = "Auto" })), 200, "Auto mode")
weekday(); H.at(7, 30); mock.sent_devices = {}
H.motion(303); sent()
H.wait(8); H.motion(301); sent()
H.wait(8); H.motion(303); sent()
_, f = mock.api("GET", "/api/feedback")
T.eq(f.auto, true, "in Auto")
local kinds = {}
for _, it in ipairs(f.items) do kinds[#kinds + 1] = it.kind end
T.ok(#f.items >= 3, "actions listed: " .. table.concat(kinds, ", "))
T.eq(f.items[1].kind, "ahead_off", "newest first: the kitchen it got wrong, off again")
local ahead
for _, it in ipairs(f.items) do if it.kind == "ahead" then ahead = it end end
T.ok(ahead, "the kitchen lit ahead is listed")
T.eq(ahead.room_name, "Kitchen", "with the room's name"); T.eq(ahead.from_name, "Hall", "and where they were expected from")
T.eq(ahead.lights[1].name, "Kitchen Downlights", "the light's name"); T.eq(ahead.lights[1].level, 100, "and the level it set")
T.ok(ahead.band:find("Weekday", 1, true), "the time band: " .. tostring(ahead.band))
T.eq(ahead.hint, "wrong_room", "the driver's own guess: wrong room"); T.eq(ahead.hint_why, "They went somewhere else", "and why")
T.ok(#f.scores.ahead >= 5 and f.scores.ahead[1].id == "good", "what it can be scored as, Right first")
T.eq(f.summary.unscored, #f.items, "all still to score")

-- scored from Composer
local r
st, r = mock.api("PUT", "/api/feedback", { id = ahead.id, score = "wrong_room", note = "Went back upstairs" })
T.eq(st, 200, "scored")
local function item(list, id) for _, it in ipairs(list.items) do if it.id == id then return it end end end
local a2 = item(r, ahead.id)
T.eq(a2.score, "wrong_room", "score kept"); T.eq(a2.note, "Went back upstairs", "note kept"); T.eq(a2.by, "composer", "from Composer")
T.eq(r.summary.scored, 1, "one scored")
T.eq((mock.api("PUT", "/api/feedback", { id = ahead.id, score = "too_loud" })), 400, "not a score for this action")
T.eq((mock.api("PUT", "/api/feedback", { id = 9999, score = "good" })), 400, "no such action")
local on
for _, it in ipairs(r.items) do if it.kind == "auto_on" then on = it end end
_, r = mock.api("PUT", "/api/feedback", { id = on.id, score = "good" })
T.eq(r.summary.good, 1, "one right"); T.eq(r.summary.right, 0.5, "half right")
-- cleared again
_, r = mock.api("PUT", "/api/feedback", { id = on.id, score = "" })
T.eq(item(r, on.id).score, nil, "cleared"); T.eq(r.summary.scored, 1, "one scored again")
-- a miss
st, r = mock.api("POST", "/api/feedback/missed", { room = "kit", what = "no_on", note = "Dark at 18:30" })
T.eq(st, 200, "miss reported"); T.eq(r.items[1].kind, "missed", "listed first"); T.eq(r.items[1].score, "no_on", "what went wrong")
T.eq((mock.api("POST", "/api/feedback/missed", { room = "attic", what = "no_on" })), 404, "a room that isn't there")
T.eq((mock.api("POST", "/api/feedback/missed", { room = "kit", what = "maybe" })), 400, "say what went wrong")
-- the same thing twice in a room: advice
local wrong2 = FB.add(S.fb, { t = mock.clock, kind = "ahead", room = "kit", from = "hal", lights = { 202 } }, nil, mock.clock)
mock.api("PUT", "/api/feedback", { id = wrong2.id, score = "wrong_room" })
_, r = mock.api("GET", "/api/feedback")
T.eq(r.summary.advice[1] and r.summary.advice[1].key, "ahead/wrong_room", "advice for the same problem twice")
T.eq(r.summary.advice[1].room_name, "Kitchen", "in the kitchen")
-- unchanged: the same key, nothing sent again
local _, same = mock.api("GET", "/api/feedback?key=" .. r.key)
T.eq(same.same, true, "unchanged: same")

-- saved (score: straight away) in both places, and back after a restart
T.ok(mock.files["feedback.json"] and mock.files["feedback.json"]:find("wrong_room", 1, true), "saved to feedback.json")
T.ok(mock.persist["feedback"] and mock.persist["feedback"]:find("wrong_room", 1, true), "and to persist")
T.ok(mock.props_updated["Feedback"]:find("scored", 1, true), "Feedback property: " .. mock.props_updated["Feedback"])
local n_before = #S.fb.items
mock.files["settings.json"] = nil
mock.boot()
_, r = mock.api("GET", "/api/feedback")
T.eq(#r.items, n_before, "the list is back after a restart")
T.eq(item(r, ahead.id).score, "wrong_room", "with its scores")

-- an unreadable copy: not saved over until a person scores something
local keep = "{ not json"
mock.files["feedback.json"], mock.persist["feedback"] = keep, keep
mock.files["settings.json"] = nil
mock.boot()
T.eq(S.fb_unreadable, true, "unreadable: flagged")
T.ok(mock.props_updated["Feedback"]:find("Couldn't read", 1, true), "and said in the property")
_, r = mock.api("GET", "/api/feedback")
T.eq(r.unreadable, true, "the page says so"); T.eq(#r.items, 0, "a new list")
FB.add(S.fb, { t = mock.clock, kind = "auto_on", room = "kit", lights = { 202 } }, nil, mock.clock); S.fb_dirty = true
mock.advance(120)
T.eq(mock.files["feedback.json"], keep, "a new action doesn't save over the unreadable copy")
local id1 = S.fb.items[1].id
mock.api("PUT", "/api/feedback", { id = id1, score = "good" })
T.ok(mock.files["feedback.json"]:find('"good"', 1, true), "a person's score: saved")
T.eq(S.fb_unreadable, nil, "and no longer flagged")

-- the Feedback button: registers, its page, its icon (a dot while there's something to score)
local MAIN = { ExecuteCommand = ExecuteCommand }
local root = package.path:match("^([^;]*)drivers/main/%?%.lua") or ""
local real_id = C4.GetDeviceID
C4.GetDeviceID = function() return 720 end
dofile(root .. "drivers/control/driver.lua")
VIEW_KIND = "feedback"
Properties["Main Driver"] = "100"; Properties["Theme"] = "Light"
mock.sent_devices, mock.proxy_out = {}, {}
OnDriverLateInit()
local reg = mock.sent_devices[1]
T.eq(reg.params.KIND, "feedback", "registers as a Feedback button")
C4.GetDeviceID = real_id
mock.sent_devices = {}
MAIN.ExecuteCommand("IO_REGISTER_VIEW", reg.params)
local info = mock.sent_devices[1]
T.ok(info.params.WEB_URL:find("feedback.html?view=feedback&v=720&theme=light", 1, true), "its page: " .. info.params.WEB_URL)
C4.GetDeviceID = function() return 720 end
ExecuteCommand(info.cmd, info.params)
T.eq(mock.last_proxy(5001, "URL_CHANGED").params.url, info.params.WEB_URL, "web view address set")
T.eq(mock.last_proxy(5001, "ICON_CHANGED").params.icon, "feedback", "all scored: plain icon")
C4.GetDeviceID = real_id
-- a new action: the dot
mock.sent_devices = {}
S.feedback_note({ t = mock.clock, kind = "auto_off", room = "kit", lights = { 202 } })
local push = mock.sent_devices[#mock.sent_devices]
T.eq(push and push.params.ICON, "feedback_new", "something to score: the dot")
C4.GetDeviceID = function() return 720 end
ExecuteCommand(push.cmd, push.params)
T.eq(mock.last_proxy(5001, "ICON_CHANGED").params.icon, "feedback_new", "button shows it")
C4.GetDeviceID = real_id
ExecuteCommand = MAIN.ExecuteCommand   -- (the button driver replaced it: Composer's requests go to the main driver)

-- its page's requests (through the button: REPLY_TO): reading, and scoring unless Touchscreen Feedback says no
local n = 0
local function from(btn, method, path, body)
  n = n + 1
  local data = PL.b64enc(J.encode({ ID = "f" .. n, METHOD = method, PATH = path, BODY = body and J.encode(body) or "", SIZE = "60000" }))
  mock.sent_devices = {}
  MAIN.ExecuteCommand("IO_API", { DATA = data, REPLY_TO = tostring(btn), KIND = "feedback" })
  local pieces, total = {}, nil
  for _, x in ipairs(mock.sent_devices) do
    if x.cmd == "IO_API_REPLY" then pieces[#pieces + 1] = PL.b64dec(x.params.PIECE64):match("^[^|]*|[^|]*|[^|]*|[^|]*|(.*)$") end
  end
  return J.decode(table.concat(pieces))
end
local g = from(720, "GET", "/api/feedback")
T.eq(g.status, 200, "the page reads the list through its button")
local newest = g.data.items[1]
local p = from(720, "PUT", "/api/feedback", { id = newest.id, score = "too_early" })
T.eq(p.status, 200, "scored from a touchscreen")
T.eq(item(p.data, newest.id).by, "touchscreen", "by a touchscreen")
Properties["Touchscreen Feedback"] = "Not allowed"
p = from(720, "PUT", "/api/feedback", { id = newest.id, score = "good" })
T.eq(p.status, 403, "Touchscreen Feedback: Not allowed")
T.eq(from(720, "GET", "/api/feedback").data.touch.allowed, false, "the page shows it view only")
T.eq((mock.api("PUT", "/api/feedback", { id = newest.id, score = "good" })), 200, "Composer still can")
Properties["Touchscreen Feedback"] = "Allowed"
T.eq(from(720, "PUT", "/api/settings", { debug = "Debug" }).status, 403, "nothing else changes from the page")

-- backup and restore keep the feedback
local _, bk = mock.api("GET", "/api/backup")
T.ok(bk.feedback and #bk.feedback.items == #S.fb.items, "in the backup")
local count = #S.fb.items
S.fb = FB.new()
T.eq((mock.api("PUT", "/api/backup", bk)), 200, "restored")
T.eq(#S.fb.items, count, "the feedback is back")

-- the Floorplan tab in Composer: the locked plan, everything allowed
local _, v = mock.api("GET", "/api/view")
T.eq(v.kind, "plan", "Floorplan tab: a floorplan view"); T.eq(v.lights, true, "lights may be switched"); T.eq(v.control, true, "and room control")
mock.sent_devices = {}
T.eq((mock.api("POST", "/api/light", { id = 201, on = true })), 200, "a light switched from Composer")
local cmd
for _, x in ipairs(mock.sent_devices) do if x.id == 201 then cmd = x.cmd end end
T.eq(cmd, "ON", "ON sent")
T.eq((mock.api("PUT", "/api/view/prefs", { show = { names = false } })), 200, "its view settings kept")
T.eq(S.settings.ui.views.composer.show.names, false, "under its own key")

-- lib: the driver's own guesses
local d = FB.new()
local w = FB.add(d, { t = 100, kind = "warn", room = "kit", lights = { 1 } }, nil, 100)
FB.add(d, { t = 110, kind = "came_back", room = "kit" }, nil, 110)
T.eq(w.hint, "too_early", "came back during the warning: the warning was too early")
local o = FB.add(d, { t = 200, kind = "auto_on", room = "liv", lights = { 2 } }, nil, 200)
FB.add(d, { t = 260, kind = "hold", room = "liv" }, nil, 260)
T.eq(o.hint, "wrong_lights", "changed by hand straight after: the wrong lights")
local a = FB.add(d, { t = 300, kind = "ahead", room = "bed", lights = { 3 } }, nil, 300)
FB.add(d, { t = 350, kind = "ahead_off", room = "bed", why = "timeout" }, nil, 350)
T.eq(a.hint, "not_needed", "nobody came: not needed")
for i = 1, FB.MAX + 5 do FB.add(d, { t = 400 + i, kind = "auto_off", room = "kit" }, nil, 400 + i) end
T.eq(#d.items, FB.MAX, "at most " .. FB.MAX .. " kept")
T.eq(FB.clean({ v = 2 }), nil, "another format: not used")
return T.n
