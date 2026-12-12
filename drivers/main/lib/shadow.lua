--[[
  Shadow mode: what the driver would do, scored against what people did. Nothing here sends a command.

  The driver would, on each move into a room:
    - predict the next room (from the last two rooms, or the last one) when the model is sure enough, and light
      the path there: that room's linked lights at the path level for the time of day;
  on each visit to a room:
    - turn on that room's linked lights, at their usual level, unless they are on already;
  when a room has been still for its vacancy time:
    - turn its lights off.
  Scored each day:
    moves, pred (moves with a prediction made beforehand), right (the person went where it said)
    on_hit (it would have turned a light on and so did a person), on_false (it would have, nobody did),
    on_miss (a person turned on a light it wouldn't have)
    vac (rooms it would have turned off), early (motion came back within EARLY_S: too soon), saved (light-seconds
    in empty rooms it would have saved: from its off until someone came back or turned the light off)
    unused (from 0.4.7): rooms it predicted that nobody went to (a prediction of two rooms, one right: 1 unused)
  stats = { days = { ["YYYY-MM-DD"] = { moves, pred, right, unused, on_hit, on_false, on_miss, vac, early, saved,
                                        w = { ["<level>"] = { pred, right, unused } },
                                        rooms = { [room] = { pred, right, unused, w = { ["<level>"] = { pred, right, unused } } } } } } }
  What if (from 0.4.7): at each move it also predicts at each of SH.LEVELS, as if Prediction Confidence were that
  level for every room (no Light ahead sliders), and scores those the same way, in w. Nothing else uses them.
]]
local MD = require("lib.model")

local SH = {}
SH.EARLY_S = 120       -- motion back this soon after the would-be off: too early
SH.PREDICT_FOR = 3 * 3600   -- a prediction lasts while they stay in the room (it ends when the room goes empty), at most this long
SH.KEEP_DAYS = 14
SH.RECENT = 60
SH.LEVELS = { 80, 60, 50, 40, 30, 20 }   -- the what-if confidence levels (%)
SH.GATE_RIGHT = 0.7    -- the gate for Auto, in each main room: this share right...
SH.GATE_UNUSED = 0.5   -- ...and at most this many rooms predicted for nobody, per prediction
SH.GATE_PRED = 20      -- ...over this many predictions or more in all

function SH.new() return { pending = nil, whatif = nil, would_on = {}, left = {}, offs = {}, recent = {} } end


local function day_of(stats, t)
  stats.days = stats.days or {}
  local k = os.date("%Y-%m-%d", t)
  local d = stats.days[k]
  if not d then
    d = { moves = 0, pred = 0, right = 0, unused = 0, on_hit = 0, on_false = 0, on_miss = 0, vac = 0, early = 0, saved = 0, rooms = {} }
    stats.days[k] = d
    -- keep two weeks
    local cut = os.date("%Y-%m-%d", t - SH.KEEP_DAYS * 86400)
    for key in pairs(stats.days) do if key < cut then stats.days[key] = nil end end
  end
  return d
end

-- light-seconds saved: lights it would have turned off, from then until someone came back or turned them off
local function saved(stats, st, room, t, only)
  local o = st.offs[room]
  if not o then return end
  local d = day_of(stats, t)
  for l in pairs(o.lights) do
    if not only or only == l then d.saved = d.saved + math.max(0, t - o.t); o.lights[l] = nil end
  end
  if not next(o.lights) then st.offs[room] = nil end
end

local function note(st, item)
  table.insert(st.recent, item)
  if #st.recent > SH.RECENT then table.remove(st.recent, 1) end
end
SH.note = note
-- automatic control is off in the room (scored all the same; the report marks it)
local function off_here(ctx, room) return (ctx.held and ctx.held(room)) and true or nil end
--- Auto mode's own counts in the day's stats (lib/auto.lua)
function SH.count(stats, t, field) local d = day_of(stats, t); d[field] = (d[field] or 0) + 1 end

SH.AHEAD_MAX = 3     -- rooms lit ahead at once, at most

--- a room's Light ahead slider (0-100, from the floorplan's room.ahead) as the chance it needs of being the next
--- room: 100 lights it ahead at a 10% chance, 0 never (only once someone is in it). nil: the home's setting, conf.
function SH.threshold(ahead, conf)
  local a = tonumber(ahead)
  if not a then return conf end
  if a <= 0 then return nil end
  return 1 - 0.9 * math.min(100, a) / 100
end
function SH.slider(conf) return math.floor((1 - conf) / 0.9 * 100 + 0.5) end   -- the slider position for a chance

--- The rooms the driver is sure enough about: [{ room, p, n }], most likely first. conf (0-1) and min_n from the
--- settings; thr(room) -> the chance that room needs (its Light ahead slider), nil for a room never lit ahead.
--- Without thr: the two likeliest at conf or more.
function SH.predict(model, band, prev, from, conf, min_n, thr)
  local list, n = MD.next_rooms(model, band, prev, from)
  local out = {}
  if n < min_n then return out end
  for i, x in ipairs(list) do
    local need
    if thr then need = thr(x.room) elseif i <= 2 then need = conf end
    if need and x.p >= need - 1e-9 and #out < SH.AHEAD_MAX then out[#out + 1] = x end
  end
  return out
end

--- the lights linked to a room at this time of day: [{ light, level }]
--- (over(room, light, band) -> a level set by hand for that time of day, or nil: the learned level; 0.6.3)
--- A level set by hand (above 0%) links the light there too, learned or not (0.6.13); sets(room, band) -> the lights
--- with a level set there: { { light, level } }, for those with nothing learned there yet.
function SH.lights(model, band, room, skip, over, sets)
  local out, seen = {}, {}
  for _, x in ipairs(MD.links(model, band, room)) do
    seen[x.light] = true
    local set = over and over(room, x.light, band)
    if (x.linked or (set and set > 0)) and not (skip and skip[x.light]) and set ~= 0 then   -- (set to 0%: kept off there then)
      out[#out + 1] = { light = x.light, level = set or x.level or 100, set = set ~= nil }
    end
  end
  for _, x in ipairs(sets and sets(room, band) or {}) do
    if not seen[x.light] and x.level > 0 and not (skip and skip[x.light]) then out[#out + 1] = { light = x.light, level = x.level, set = true } end
  end
  return out
end

-- score one prediction (rooms: a list of rooms, or of { room }) into a day's totals and a room's
local function tally(a, b, rooms, to)
  local right = false
  for _, x in ipairs(rooms) do if (type(x) == "table" and x.room or x) == to then right = true end end
  local unused = #rooms - (right and 1 or 0)
  for _, c in ipairs({ a, b }) do
    c.pred = (c.pred or 0) + 1
    c.unused = (c.unused or 0) + unused
    if right then c.right = (c.right or 0) + 1 end
  end
  return right
end

--- ctx: { band = fn(t), band_id = fn(t), conf, min_n, path_level = fn(t), levels = { [light] = level },
---        over = fn(room, light, band) -> the level set by hand for a light there at that time of day (nil: learned),
---        thr = fn(room) -> the chance a room needs to be lit ahead (SH.threshold), occupied = fn(room),
---        ahead = { [light] = level } lights this driver lit ahead (Auto mode: they count as off at a visit),
---        held = fn(room) -> true while automatic control is off in that room (lib/control.lua). Shadow mode
---        ignores it and scores those rooms too (from 0.4.5), so learning can still be judged there; Auto mode
---        reads it and leaves those rooms alone }
function SH.move(st, stats, model, ctx, prev, from, to, t)
  local d = day_of(stats, t)
  d.moves = d.moves + 1
  local p = st.pending
  if p and p.from == from and t - p.t <= SH.PREDICT_FOR then
    d.rooms[from] = d.rooms[from] or { pred = 0, right = 0 }
    local right = tally(d, d.rooms[from], p.rooms, to)
    note(st, { t = t, kind = right and "right" or "wrong", from = from, to = to, said = p.rooms[1].room })
  end
  st.pending = nil
  -- what if: the same, at each level
  local w = st.whatif
  if w and w.from == from and t - w.t <= SH.PREDICT_FOR then
    d.rooms[from] = d.rooms[from] or { pred = 0, right = 0 }
    local r = d.rooms[from]
    d.w, r.w = d.w or {}, r.w or {}
    for k, rooms in pairs(w.sets) do
      d.w[k] = d.w[k] or { pred = 0, right = 0, unused = 0 }
      r.w[k] = r.w[k] or { pred = 0, right = 0, unused = 0 }
      tally(d.w[k], r.w[k], rooms, to)
    end
  end
  st.whatif = nil
  local band = ctx.band(t)
  local sets, any = {}, false
  for _, lv in ipairs(SH.LEVELS) do
    local rs = SH.predict(model, band, from, to, lv / 100, ctx.min_n, function() return lv / 100 end)
    if #rs > 0 then
      local names = {}
      for i, x in ipairs(rs) do names[i] = x.room end
      sets[tostring(lv)] = names; any = true
    end
  end
  if any then st.whatif = { from = to, t = t, sets = sets } end
  -- the next prediction, from the room they are in now
  local rooms = SH.predict(model, band, from, to, ctx.conf, ctx.min_n, ctx.thr)
  if #rooms > 0 then
    st.pending = { from = to, rooms = rooms, t = t }
    local path = SH.path(st, model, ctx, rooms, t)
    local also = {}
    for i = 2, #rooms do also[#also + 1] = rooms[i].room end
    note(st, { t = t, kind = "predict", from = to, to = rooms[1].room, p = rooms[1].p, path = path, also = also,
      ctl_off = off_here(ctx, rooms[1].room) })
  end
end

--- the path lights for the rooms predicted: [{ light, level, room }] (the linked lights of each room ahead that
--- is empty (control on or off: Auto mode checks that itself), at the path level for the time of day, no brighter than their usual level)
function SH.path(st, model, ctx, rooms, t)
  local level = ctx.path_level(t)
  local path = {}
  if level <= 0 then return path end
  for _, r in ipairs(rooms) do
    if not (ctx.occupied and ctx.occupied(r.room)) then
      for _, x in ipairs(SH.lights(model, ctx.band(t), r.room, ctx.skip, ctx.over, ctx.sets)) do
        if not (ctx.skip_path and ctx.skip_path(x.light)) then path[#path + 1] = { light = x.light, level = math.min(level, x.level), room = r.room } end
      end
    end
  end
  return path
end

--- someone came into a room: the lights it would turn on
function SH.enter(st, stats, model, ctx, room, t)
  local want = {}
  local list = {}
  for _, x in ipairs(SH.lights(model, ctx.band(t), room, ctx.skip, ctx.over, ctx.sets)) do
    if (ctx.levels[x.light] or 0) == 0 or (ctx.ahead and ctx.ahead[x.light]) then want[x.light] = x.level; list[#list + 1] = x end
  end
  st.would_on[room] = want
  if #list > 0 then note(st, { t = t, kind = "on", room = room, lights = list, ctl_off = off_here(ctx, room) }) end
  -- back in a room it would have turned off moments ago: too early (and nothing saved); later, the time saved
  local left = st.left[room]
  if left and t - left <= SH.EARLY_S then
    local d = day_of(stats, t)
    d.early = d.early + 1
    note(st, { t = t, kind = "early", room = room, after = t - left })
    st.offs[room] = nil
  else saved(stats, st, room, t) end
  st.left[room] = nil
end

--- the visit is over (the room was still for its vacancy time): score the lights, and the would-be off
function SH.leave(st, stats, ctx, room, visit, t)
  local d = day_of(stats, t)
  local want = st.would_on[room] or {}
  for l in pairs(want) do
    if MD.wanted(visit, l) then d.on_hit = d.on_hit + 1 else d.on_false = d.on_false + 1 end
  end
  for l in pairs(visit.on) do if not want[l] and not visit.before[l] then d.on_miss = d.on_miss + 1 end end
  st.would_on[room] = nil
  if st.pending and st.pending.from == room then st.pending = nil end   -- they left without the move it expected (or went out)
  if st.whatif and st.whatif.from == room then st.whatif = nil end
  if visit.walked_out then return end   -- (Auto mode: they turned it dark and walked out; no vacancy decision to score)
  -- it would turn off whatever is on in the room now
  local off = {}
  for _, l in ipairs(visit.lights or {}) do if (ctx.levels[l] or 0) > 0 then off[#off + 1] = l end end
  d.vac = d.vac + 1
  st.left[room] = t
  if #off > 0 then
    local set = {}
    for _, l in ipairs(off) do set[l] = true end
    st.offs[room] = { t = t, lights = set }
    note(st, { t = t, kind = "off", room = room, lights = off, ctl_off = off_here(ctx, room) })
  end
end

--- a person turned a light off: if it would already have been off, that time was saved
function SH.off(st, stats, room, light, gap, timer, t) saved(stats, st, room, t, light) end

--- a prediction nobody acted on goes stale
function SH.expire(st, t)
  if st.pending and t - st.pending.t > SH.PREDICT_FOR then st.pending = nil end
  if st.whatif and t - st.whatif.t > SH.PREDICT_FOR then st.whatif = nil end
end

-- the gate over per-room counts { [room] = { pred, right, unused } } with `total` predictions in all: the rooms with
-- the most predictions, making up 80% of them, are the main rooms; each needs SH.GATE_RIGHT right and at most
-- SH.GATE_UNUSED rooms predicted for nobody per prediction. Days from before 0.4.7 have no unused count (0).
local function gate(rooms, total)
  local list = {}
  for r, x in pairs(rooms) do
    if x.pred > 0 then list[#list + 1] = { room = r, pred = x.pred, right = x.right, unused = x.unused or 0,
      share = x.pred > 0 and x.right / x.pred or 0, per = x.pred > 0 and (x.unused or 0) / x.pred or 0 } end
  end
  table.sort(list, function(a, b) if a.pred ~= b.pred then return a.pred > b.pred end return a.room < b.room end)
  local acc, main, ok = 0, {}, total >= SH.GATE_PRED
  for _, x in ipairs(list) do
    if acc < 0.8 * total then
      main[#main + 1] = x.room; x.main = true
      x.low = x.share < SH.GATE_RIGHT
      x.wasteful = x.per > SH.GATE_UNUSED
      if x.low or x.wasteful then ok = false end
      acc = acc + x.pred
    end
  end
  return list, main, ok and #main > 0
end
SH.gate = gate

--- totals over the last `days` days, and per room, and the gate for Auto (see gate). whatif: one entry per level
--- in SH.LEVELS: { level, pred, right, unused, score, coverage, per (unused per prediction), ready, rooms }
function SH.score(stats, t, days)
  days = days or 7
  local cut = os.date("%Y-%m-%d", t - (days - 1) * 86400)
  local tot = { moves = 0, pred = 0, right = 0, unused = 0, on_hit = 0, on_false = 0, on_miss = 0, vac = 0, early = 0, saved = 0,
    ahead = 0, ahead_used = 0, ahead_off = 0, auto_on = 0, auto_off = 0 }   -- (the last five: Auto mode)
  local rooms, wt, wr = {}, {}, {}
  local function add(into, x)
    into.pred = into.pred + (x.pred or 0); into.right = into.right + (x.right or 0); into.unused = into.unused + (x.unused or 0)
  end
  local function z() return { pred = 0, right = 0, unused = 0 } end
  for k, d in pairs(stats.days or {}) do
    if k >= cut then
      for f in pairs(tot) do tot[f] = tot[f] + (d[f] or 0) end
      for lv, x in pairs(d.w or {}) do wt[lv] = wt[lv] or z(); add(wt[lv], x) end
      for r, x in pairs(d.rooms or {}) do
        rooms[r] = rooms[r] or z(); add(rooms[r], x)
        for lv, y in pairs(x.w or {}) do
          wr[lv] = wr[lv] or {}; wr[lv][r] = wr[lv][r] or z(); add(wr[lv][r], y)
        end
      end
    end
  end
  local list, main, ready = gate(rooms, tot.pred)
  tot.score = tot.pred > 0 and tot.right / tot.pred or nil
  tot.coverage = tot.moves > 0 and tot.pred / tot.moves or nil
  tot.per = tot.pred > 0 and tot.unused / tot.pred or nil
  local whatif = {}
  for _, lv in ipairs(SH.LEVELS) do
    local k = tostring(lv)
    local x = wt[k] or z()
    local wl, _, wok = gate(wr[k] or {}, x.pred)
    whatif[#whatif + 1] = { level = lv, pred = x.pred, right = x.right, unused = x.unused,
      score = x.pred > 0 and x.right / x.pred or nil, coverage = tot.moves > 0 and x.pred / tot.moves or nil,
      per = x.pred > 0 and x.unused / x.pred or nil, ready = wok, rooms = wl }
  end
  return { totals = tot, rooms = list, main = main, ready = ready, whatif = whatif }
end

return SH
