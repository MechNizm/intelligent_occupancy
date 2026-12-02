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
  stats = { days = { ["YYYY-MM-DD"] = { moves, pred, right, on_hit, on_false, on_miss, vac, early, saved,
                                        rooms = { [room] = { pred, right } } } } }
]]
local MD = require("lib.model")

local SH = {}
SH.EARLY_S = 120       -- motion back this soon after the would-be off: too early
SH.PREDICT_FOR = 3 * 3600   -- a prediction lasts while they stay in the room (it ends when the room goes empty), at most this long
SH.KEEP_DAYS = 14
SH.RECENT = 60

function SH.new() return { pending = nil, would_on = {}, left = {}, offs = {}, recent = {}, held = {} } end


local function day_of(stats, t)
  stats.days = stats.days or {}
  local k = os.date("%Y-%m-%d", t)
  local d = stats.days[k]
  if not d then
    d = { moves = 0, pred = 0, right = 0, on_hit = 0, on_false = 0, on_miss = 0, vac = 0, early = 0, saved = 0, rooms = {} }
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
function SH.lights(model, band, room, skip)
  local out = {}
  for _, x in ipairs(MD.links(model, band, room)) do if x.linked and not (skip and skip[x.light]) then out[#out + 1] = { light = x.light, level = x.level or 100 } end end
  return out
end

--- ctx: { band = fn(t), band_id = fn(t), conf, min_n, path_level = fn(t), levels = { [light] = level },
---        thr = fn(room) -> the chance a room needs to be lit ahead (SH.threshold), occupied = fn(room),
---        ahead = { [light] = level } lights this driver lit ahead (Auto mode: they count as off at a visit),
---        held = fn(room) -> true while automatic control is off in that room (lib/control.lua): nothing would
---        be done there, and those visits aren't scored }
function SH.move(st, stats, model, ctx, prev, from, to, t)
  local d = day_of(stats, t)
  d.moves = d.moves + 1
  local p = st.pending
  if p and p.from == from and t - p.t <= SH.PREDICT_FOR then
    local right = false
    for _, x in ipairs(p.rooms) do if x.room == to then right = true end end
    d.pred = d.pred + 1
    d.rooms[from] = d.rooms[from] or { pred = 0, right = 0 }
    d.rooms[from].pred = d.rooms[from].pred + 1
    if right then d.right = d.right + 1; d.rooms[from].right = d.rooms[from].right + 1 end
    note(st, { t = t, kind = right and "right" or "wrong", from = from, to = to, said = p.rooms[1].room })
  end
  st.pending = nil
  -- the next prediction, from the room they are in now
  local rooms = SH.predict(model, ctx.band(t), from, to, ctx.conf, ctx.min_n, ctx.thr)
  if #rooms > 0 then
    st.pending = { from = to, rooms = rooms, t = t }
    local path = SH.path(st, model, ctx, rooms, t)
    local also = {}
    for i = 2, #rooms do also[#also + 1] = rooms[i].room end
    note(st, { t = t, kind = "predict", from = to, to = rooms[1].room, p = rooms[1].p, path = path, also = also })
  end
end

--- the path lights for the rooms predicted: [{ light, level, room }] (the linked lights of each room ahead that
--- is empty and under control, at the path level for the time of day, no brighter than their usual level)
function SH.path(st, model, ctx, rooms, t)
  local level = ctx.path_level(t)
  local path = {}
  if level <= 0 then return path end
  for _, r in ipairs(rooms) do
    if not (ctx.held and ctx.held(r.room)) and not (ctx.occupied and ctx.occupied(r.room)) then
      for _, x in ipairs(SH.lights(model, ctx.band(t), r.room, ctx.skip)) do
        if not (ctx.skip_path and ctx.skip_path(x.light)) then path[#path + 1] = { light = x.light, level = math.min(level, x.level), room = r.room } end
      end
    end
  end
  return path
end

--- someone came into a room: the lights it would turn on
function SH.enter(st, stats, model, ctx, room, t)
  st.held = st.held or {}
  if ctx.held and ctx.held(room) then
    -- control is off here: it would do nothing, and the visit isn't scored
    st.held[room] = true; st.would_on[room] = nil; st.left[room] = nil; st.offs[room] = nil
    return
  end
  st.held[room] = nil
  local want = {}
  local list = {}
  for _, x in ipairs(SH.lights(model, ctx.band(t), room, ctx.skip)) do
    if (ctx.levels[x.light] or 0) == 0 or (ctx.ahead and ctx.ahead[x.light]) then want[x.light] = x.level; list[#list + 1] = x end
  end
  st.would_on[room] = want
  if #list > 0 then note(st, { t = t, kind = "on", room = room, lights = list }) end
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
  if (st.held and st.held[room]) or (ctx.held and ctx.held(room)) then
    if st.held then st.held[room] = nil end
    st.would_on[room] = nil
    if st.pending and st.pending.from == room then st.pending = nil end
    return
  end
  local d = day_of(stats, t)
  local want = st.would_on[room] or {}
  for l in pairs(want) do
    if MD.wanted(visit, l) then d.on_hit = d.on_hit + 1 else d.on_false = d.on_false + 1 end
  end
  for l in pairs(visit.on) do if not want[l] and not visit.before[l] then d.on_miss = d.on_miss + 1 end end
  st.would_on[room] = nil
  if st.pending and st.pending.from == room then st.pending = nil end   -- they left without the move it expected (or went out)
  -- it would turn off whatever is on in the room now
  local off = {}
  for _, l in ipairs(visit.lights or {}) do if (ctx.levels[l] or 0) > 0 then off[#off + 1] = l end end
  d.vac = d.vac + 1
  st.left[room] = t
  if #off > 0 then
    local set = {}
    for _, l in ipairs(off) do set[l] = true end
    st.offs[room] = { t = t, lights = set }
    note(st, { t = t, kind = "off", room = room, lights = off })
  end
end

--- a person turned a light off: if it would already have been off, that time was saved
function SH.off(st, stats, room, light, gap, timer, t) saved(stats, st, room, t, light) end

--- a prediction nobody acted on goes stale
function SH.expire(st, t)
  if st.pending and t - st.pending.t > SH.PREDICT_FOR then st.pending = nil end
end

--- totals over the last `days` days, and per room. Rooms with the most predictions making up 80% of them are
--- the main rooms; the gate for Auto is 70% right in each of them (with 20 predictions or more in all).
function SH.score(stats, t, days)
  days = days or 7
  local cut = os.date("%Y-%m-%d", t - (days - 1) * 86400)
  local tot = { moves = 0, pred = 0, right = 0, on_hit = 0, on_false = 0, on_miss = 0, vac = 0, early = 0, saved = 0,
    ahead = 0, ahead_used = 0, ahead_off = 0, auto_on = 0, auto_off = 0 }   -- (the last five: Auto mode)
  local rooms, list = {}, {}
  for k, d in pairs(stats.days or {}) do
    if k >= cut then
      for f in pairs(tot) do tot[f] = tot[f] + (d[f] or 0) end
      for r, x in pairs(d.rooms or {}) do
        rooms[r] = rooms[r] or { pred = 0, right = 0 }
        rooms[r].pred = rooms[r].pred + x.pred; rooms[r].right = rooms[r].right + x.right
      end
    end
  end
  for r, x in pairs(rooms) do list[#list + 1] = { room = r, pred = x.pred, right = x.right, share = x.pred > 0 and x.right / x.pred or 0 } end
  table.sort(list, function(a, b) return a.pred > b.pred end)
  local acc, main, ok = 0, {}, tot.pred >= 20
  for _, x in ipairs(list) do
    if acc < 0.8 * tot.pred then
      main[#main + 1] = x.room; x.main = true
      if x.share < 0.7 then ok = false end
      acc = acc + x.pred
    end
  end
  tot.score = tot.pred > 0 and tot.right / tot.pred or nil
  tot.coverage = tot.moves > 0 and tot.pred / tot.moves or nil
  return { totals = tot, rooms = list, main = main, ready = ok and #main > 0 }
end

return SH
