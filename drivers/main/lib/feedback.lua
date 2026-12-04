--[[
  Feedback on Auto mode (0.5.0): the last things Auto mode did, each of which a person can score (right, too
  early, too late, wrong room...), plus things it missed. Shown on the Feedback tab in Composer and on the
  Intelligent Occupancy Feedback button's page.

  doc (saved as "feedback": a persist value plus feedback.json, as the settings):
    { v = 1, next = <id>, rev = <n>,
      items = [ { id, t, kind, room, from, why, lights = [ids], levels = { [id] = level }, band,
                  hint = score id the driver guessed itself (nil: none), hint_why = text,
                  score = score id (nil: not scored), note = text, scored_at = t, by = "composer" | "touchscreen" } ],
      tally = { ["YYYY-MM-DD"] = { ["kind/score"] = n } } }   -- scores by day, kept 60 days after their items go

  kinds (from lib/auto.lua's notes): ahead (lit a room ahead), auto_on (lit a room they came into), ahead_off
  (turned off a room lit ahead), warn (dimmed an empty room as a warning), auto_off (turned an empty room off),
  came_back (someone came back during a warning: lights put back), hold (a person took over: room on hold);
  and missed (a person reported something Auto mode didn't do).
]]
local J = require("lib.json")

local F = {}
F.MAX = 120          -- items kept (oldest go first; scored or not)
F.TALLY_DAYS = 60
F.NOTE_MAX = 200

-- what each kind can be scored as, in the order the page shows them ("good" first)
F.SCORES = {
  ahead = { { "good", "Right" }, { "too_early", "Too early" }, { "too_late", "Too late" }, { "wrong_room", "Wrong room" },
    { "not_needed", "Not needed" }, { "too_bright", "Too bright" }, { "too_dim", "Too dim" } },
  auto_on = { { "good", "Right" }, { "too_late", "Too late" }, { "not_needed", "Not needed" }, { "wrong_lights", "Wrong lights" },
    { "too_bright", "Too bright" }, { "too_dim", "Too dim" } },
  ahead_off = { { "good", "Right" }, { "too_early", "Too early: still on the way" }, { "should_stay", "Should have stayed on" } },
  warn = { { "good", "Right" }, { "too_early", "Too early: still there" }, { "too_late", "Too late" }, { "not_needed", "Not needed" } },
  auto_off = { { "good", "Right" }, { "too_early", "Too early" }, { "too_late", "Too late" }, { "should_stay", "Should have stayed on" },
    { "wrong_lights", "Wrong lights" } },
  came_back = { { "good", "Right to bring them back" }, { "warn_early", "The warning came too early" } },
  hold = { { "good", "Right to leave the room alone" }, { "should_not_hold", "Shouldn't have stopped" } },
  missed = { { "no_on", "Lights didn't come on" }, { "late_on", "Lights came on late" }, { "no_off", "Lights didn't go off" },
    { "off_occupied", "Lights went off with someone there" }, { "other", "Something else" } },
}
local function valid(kind, score)
  for _, s in ipairs(F.SCORES[kind] or {}) do if s[1] == score then return true end end
  return false
end
F.valid = valid

-- what to try when the same thing is reported again and again (per room, last 7 days, 2 or more)
F.ADVICE = {
  ["ahead/too_early"] = "Lit ahead too early: raise the room's Light ahead slider (Insights tab), so it waits until it's surer.",
  ["ahead/wrong_room"] = "Lit the wrong room ahead: raise the room's Light ahead slider (Insights tab).",
  ["ahead/not_needed"] = "Lit ahead when nobody came: raise the room's Light ahead slider (Insights tab).",
  ["ahead/too_late"] = "Lit ahead too late: lower the room's Light ahead slider (Insights tab), so it acts sooner.",
  ["ahead/too_bright"] = "Path lights too bright: lower the Path Level for that time of day.",
  ["ahead/too_dim"] = "Path lights too dim: raise the Path Level for that time of day.",
  ["auto_on/too_late"] = "Lights come on late as they walk in: check the room's motion sensor covers the doorway.",
  ["auto_on/not_needed"] = "Lights come on when they aren't wanted: set the room's Automation to Off only, or turn on Night mode for it.",
  ["auto_on/too_bright"] = "Too bright on entering: set the lights where you want them a few times; it learns the usual level.",
  ["auto_on/too_dim"] = "Too dim on entering: set the lights where you want them a few times; it learns the usual level.",
  ["warn/too_early"] = "Warns while people are still there: the room's sensors may miss people sitting still. Add a sensor, or lengthen its hold time.",
  ["auto_off/too_early"] = "Lights go off too soon: lengthen the Warning Time, or check the room's sensors see people sitting still.",
  ["auto_off/should_stay"] = "Lights go off when they should stay on: set the room's Automation to On only.",
  ["auto_off/too_late"] = "Lights stay on too long after people leave: shorten the Warning Time.",
  ["came_back/warn_early"] = "Warnings come too early: the room's sensors may miss people sitting still.",
  ["hold/should_not_hold"] = "Rooms stop being switched after a change by hand: shorten the Hold Time.",
  ["missed/no_on"] = "Lights didn't come on: check the room's sensors and lights are placed on the plan, and its Automation.",
  ["missed/no_off"] = "Lights didn't go off: check Turn Off Empty Rooms, and the room's Automation.",
  ["missed/off_occupied"] = "Lights went off with someone there: the room's sensors may miss people sitting still.",
}

function F.new() return { v = 1, next = 1, rev = 1, items = J.array({}), tally = {} } end

--- a doc read back: keep what's usable
function F.clean(d)
  if type(d) ~= "table" or d.v ~= 1 or type(d.items) ~= "table" then return nil end
  local out = F.new()
  out.next = math.max(1, math.floor(tonumber(d.next) or 1))
  out.rev = math.max(1, math.floor(tonumber(d.rev) or 1))
  for _, it in ipairs(d.items) do
    if type(it) == "table" and tonumber(it.id) and tonumber(it.t) and F.SCORES[it.kind] then
      if it.score ~= nil and not valid(it.kind, it.score) then it.score = nil end
      out.items[#out.items + 1] = it
      if it.id >= out.next then out.next = it.id + 1 end
    end
  end
  out.tally = type(d.tally) == "table" and d.tally or {}
  return out
end

local function day(t) return os.date("%Y-%m-%d", math.floor(t)) end
local function tally(d, it, delta)
  if not it.score then return end
  local k = day(it.t)
  d.tally[k] = d.tally[k] or {}
  local key = it.kind .. "/" .. it.score
  local n = (d.tally[k][key] or 0) + delta
  d.tally[k][key] = n > 0 and n or nil
  if next(d.tally[k]) == nil then d.tally[k] = nil end
end

-- the latest item of one of these kinds in a room, since `since`, not scored and with no hint yet
local function latest(d, room, kinds, since)
  for i = #d.items, 1, -1 do
    local it = d.items[i]
    if it.t < since then return nil end
    if it.room == room and kinds[it.kind] and not it.score and not it.hint then return it end
  end
end

--- Auto mode did something (lib/auto.lua's note): kept, and a hint added to earlier items where this says how they
--- went. extra: { levels, band }. Returns the new item.
function F.add(d, note, extra, t)
  local it = { id = d.next, t = note.t or t, kind = note.kind, room = note.room, from = note.from, why = note.why,
    lights = J.array({}), levels = {} }
  if not F.SCORES[it.kind] then return nil end
  for _, l in ipairs(note.lights or {}) do it.lights[#it.lights + 1] = l end
  for l, lv in pairs(extra and extra.levels or {}) do it.levels[tostring(l)] = lv end
  it.band = extra and extra.band or nil
  d.next = d.next + 1
  -- what this says about what it did a little earlier
  if it.kind == "ahead_off" then
    local a = latest(d, it.room, { ahead = true }, it.t - 3600)
    if a then a.hint = note.why == "wrong" and "wrong_room" or "not_needed"
      a.hint_why = note.why == "wrong" and "They went somewhere else" or "Nobody came" end
  elseif it.kind == "came_back" then
    local w = latest(d, it.room, { warn = true }, it.t - 3600)
    if w then w.hint, w.hint_why = "too_early", "Someone moved during the warning" end
  elseif it.kind == "hold" then
    local a = latest(d, it.room, { auto_on = true, ahead = true }, it.t - 300)
    if a then a.hint, a.hint_why = (a.kind == "ahead" and "not_needed" or "wrong_lights"), "Changed by hand soon after" end
  end
  d.items[#d.items + 1] = it
  while #d.items > F.MAX do table.remove(d.items, 1) end
  d.rev = d.rev + 1
  return it
end

--- a person scores an item (score nil or "": not scored any more). Returns the item, or nil, error.
function F.score(d, id, score, note, by, t)
  id = tonumber(id)
  local it
  for _, x in ipairs(d.items) do if x.id == id then it = x end end
  if not it then return nil, "That action isn't in the list any more" end
  if score == "" then score = nil end
  if score ~= nil and not valid(it.kind, score) then return nil, "Not a score for this action" end
  tally(d, it, -1)
  it.score = score
  if note ~= nil then
    note = tostring(note):gsub("[%c]", " "):sub(1, F.NOTE_MAX)
    it.note = note ~= "" and note or nil
  end
  it.scored_at = score and t or nil
  it.by = score and by or nil
  tally(d, it, 1)
  d.rev = d.rev + 1
  return it
end

--- a person reports something Auto mode didn't do (or did wrong without a note to score)
function F.missed(d, room, what, note, by, t)
  if not valid("missed", what) then return nil, "Say what went wrong" end
  local it = F.add(d, { t = t, kind = "missed", room = room }, nil, t)
  return F.score(d, it.id, what, note or "", by, t)
end

--- drop tallies older than F.TALLY_DAYS
function F.prune(d, t)
  local cut = day(t - F.TALLY_DAYS * 86400)
  for k in pairs(d.tally) do if k < cut then d.tally[k] = nil end end
end

--- the last `days` days: { actions, scored, good, right (0-1 or nil), scores = { ["kind/score"] = n },
--- unscored, advice = [ { room, key, n, text } ] }. Advice: the same score in the same room twice or more.
function F.summary(d, t, days)
  days = days or 7
  local since = t - days * 86400
  local s = { actions = 0, scored = 0, good = 0, unscored = 0, scores = {}, advice = J.array({}) }
  local by_room = {}
  for _, it in ipairs(d.items) do
    if it.t >= since then
      if it.kind ~= "missed" then s.actions = s.actions + 1 end
      if it.score then
        s.scored = s.scored + 1
        if it.score == "good" then s.good = s.good + 1 end
        local key = it.kind .. "/" .. it.score
        s.scores[key] = (s.scores[key] or 0) + 1
        if F.ADVICE[key] and it.room then
          local r = tostring(it.room)
          by_room[r] = by_room[r] or {}
          by_room[r][key] = (by_room[r][key] or 0) + 1
        end
      elseif it.kind ~= "missed" then s.unscored = s.unscored + 1 end
    end
  end
  local graded = s.scored
  for _, it in ipairs(d.items) do if it.t >= since and it.kind == "missed" then graded = graded - 1 end end
  s.right = graded > 0 and s.good / graded or nil
  for room, keys in pairs(by_room) do
    for key, n in pairs(keys) do if n >= 2 then s.advice[#s.advice + 1] = { room = room, key = key, n = n, text = F.ADVICE[key] } end end
  end
  table.sort(s.advice, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.key < b.key end)
  return s
end

--- not scored, in the last day: the Feedback button's icon shows it
function F.unscored(d, t)
  local n = 0
  for _, it in ipairs(d.items) do if it.t >= t - 86400 and not it.score and it.kind ~= "missed" then n = n + 1 end end
  return n
end

return F
