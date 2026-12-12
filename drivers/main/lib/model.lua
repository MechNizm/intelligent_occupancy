--[[
  The learned model: counts, kept by time band and room, so it can be explained on screen and updated in
  constant time. Everything in it comes from the tracker (lib/tracker.lua), so it can be rebuilt from the log.

  model = {
    v = 1, started = t, faded_at = t, n = <events learned from>,
    bands = { ["wd:morning"] = {
      moves = { [from] = { [to] = n }, ["prev>from"] = { [to] = n } },
      rooms = { [room] = { visits = n, stay = hist, still = hist, off = hist,
                           lights = { ["<id>"] = { on = n, no = n, lvl = { [1..10] = n } } } } } } },
    devices = { ["<id>"] = { kind, state = learning | ready, since, starts, checks, agree,
                             held = { [seconds] = n } (motion sensors: how long each motion lasted, for its hold time) } },
    ready_fired = bool,
  }
  Counts fade: each night they are multiplied by 0.5 ^ (days / half-life), so a new routine takes over in weeks.
  hist: counts in buckets of seconds (EDGES), for "how long" questions (90th percentile and so on).
]]
local M = {}

M.EDGES = { 5, 15, 30, 60, 120, 180, 300, 450, 600, 900, 1200, 1800, 2700, 3600 }
M.SAMPLES = 10          -- visits in a band before that band counts as known
M.LIGHT_SAMPLES = 8     -- decisions about a light before it is linked (or ready)
M.LINK = 0.7            -- share of visits a light was turned on in, to link it to the room
M.SENSOR_STARTS = 20
M.SENSOR_AGREE = 0.85
M.SENSOR_DAYS = 2
M.READY_PROGRESS = 0.8
M.READY_VISITS = 100
M.HOLD_SAMPLES = 20     -- motions a sensor must report before its hold time is learned
M.HOLD_SHARE = 0.1      -- the hold time: the length that this share of its motions were shorter than
M.HOLD_FADE = 0.98      -- each motion fades the earlier ones (it remembers about the last 50), so the hold follows
                        -- a sensor whose timeout is changed within a hundred or so motions

function M.new(t) return { v = 1, started = t, faded_at = t, n = 0, bands = {}, devices = {}, ready_fired = false } end

local function bucket(sec)
  for i, e in ipairs(M.EDGES) do if sec <= e then return i end end
  return #M.EDGES + 1
end
local function hadd(h, sec, w) local k = tostring(bucket(sec)); h[k] = (h[k] or 0) + w end
local function htotal(h) local n = 0 for _, v in pairs(h) do n = n + v end return n end
--- the value below which share p of the samples fall
function M.percentile(h, p)
  local total = htotal(h)
  if total <= 0 then return nil end
  local acc = 0
  for i = 1, #M.EDGES + 1 do
    acc = acc + (h[tostring(i)] or 0)
    if acc >= p * total - 1e-9 then return M.EDGES[i] or 2 * M.EDGES[#M.EDGES] end
  end
  return 2 * M.EDGES[#M.EDGES]
end

local function band(m, key)
  local b = m.bands[key]
  if not b then b = { moves = {}, rooms = {} }; m.bands[key] = b end
  return b
end
local function room(m, key, r)
  local b = band(m, key)
  local x = b.rooms[r]
  if not x then x = { visits = 0, stay = {}, still = {}, off = {}, lights = {} }; b.rooms[r] = x end
  return x
end

function M.move(m, key, prev, from, to, w)
  local mv = band(m, key).moves
  mv[from] = mv[from] or {}
  mv[from][to] = (mv[from][to] or 0) + w
  if prev then
    local k2 = prev .. ">" .. from
    mv[k2] = mv[k2] or {}
    mv[k2][to] = (mv[k2][to] or 0) + w
  end
  m.n = m.n + 1
end

--- the level people wanted a light at during a visit, or nil: what a person set, else what this driver set (Auto
--- mode) when nobody turned it off again during the visit, so lights it switches keep their links
function M.wanted(visit, l)
  local lv = visit.on[l]
  if lv then return lv end
  if visit.auto and visit.auto[l] and not (visit.declined and visit.declined[l]) then return visit.auto[l] end
  return nil
end

function M.leave(m, key, r, visit, w)
  local x = room(m, key, r)
  x.visits = x.visits + w
  hadd(x.stay, math.max(0, (visit.last or visit.t0) - visit.t0), w)
  for _, l in ipairs(visit.lights or {}) do
    if not visit.before[l] and not (visit.held and visit.held[l] and not visit.on[l]) then
      local k = tostring(l)
      local s = x.lights[k] or { on = 0, no = 0, lvl = {} }
      x.lights[k] = s
      local lv = M.wanted(visit, l)
      if lv then
        s.on = s.on + w
        -- (not a level this driver used because it was set by hand: the learned level stays what people choose)
        if visit.on[l] or not (visit.auto_set and visit.auto_set[l]) then
          local b = tostring(math.max(1, math.min(10, math.ceil(lv / 10))))
          s.lvl[b] = (s.lvl[b] or 0) + w
        end
      else s.no = s.no + w end
    end
  end
  m.n = m.n + 1
end

function M.still(m, key, r, gap, w) hadd(room(m, key, r).still, gap, w) end
function M.off(m, key, r, light, gap, w) hadd(room(m, key, r).off, gap, w) end

--- a device's learning state. Returns true when it has just become Ready.
function M.device(m, id, kind, t)
  local k = tostring(id)
  local d = m.devices[k]
  -- (a contact sensor needs no learning: a door opening is a door opening)
  if not d then d = { kind = kind, state = kind == "contact" and "ready" or "learning", since = t, starts = 0, checks = 0, agree = 0 }; m.devices[k] = d end
  return d
end
function M.sensor(m, id, agree, t)
  local d = M.device(m, id, "sensor", t)
  if d.state == "ready" then return false end
  d.starts = d.starts + 1
  if agree ~= nil then d.checks = d.checks + 1; if agree then d.agree = d.agree + 1 end end
  local ok
  if d.checks >= M.SENSOR_STARTS then ok = d.agree / d.checks >= M.SENSOR_AGREE and t - d.since >= M.SENSOR_DAYS * 86400
  else ok = d.checks == 0 and d.starts >= M.SENSOR_STARTS end
  if ok then d.state = "ready"; d.ready_at = t; return true end
  return false
end
--- a motion sensor's hold time: how long it keeps showing motion after it last saw someone. A battery sensor
--- holds for 30 s to a few minutes and won't report again until then; a wired lighting or security sensor clears
--- within a few seconds. A sensor never reports a motion shorter than its hold, so a low percentile of how long its
--- motions lasted is the hold. Lengths: whole seconds below 60, 10 s steps to 300, "x" for longer.
local function hold_key(sec)
  if sec < 60 then return tostring(math.max(0, math.floor(sec))) end
  if sec < 300 then return tostring(60 + 10 * math.floor((sec - 60) / 10)) end
  return "x"
end
function M.hold_add(m, id, sec, t)
  local d = M.device(m, id, "sensor", t)
  d.held = d.held or {}
  for kk, v in pairs(d.held) do local n = v * M.HOLD_FADE; d.held[kk] = n >= 0.05 and n or nil end
  local k = hold_key(sec)
  d.held[k] = (d.held[k] or 0) + 1
end
--- (hold in seconds, motions it's from), or (nil, motions) while there are too few
function M.hold(m, id)
  local d = m and m.devices and m.devices[tostring(id)]
  local h = d and d.held
  if not h then return nil, 0 end
  local total = htotal(h)
  if total < M.HOLD_SAMPLES then return nil, total end
  local keys = {}
  for k in pairs(h) do if k ~= "x" then keys[#keys + 1] = tonumber(k) end end
  table.sort(keys)
  local acc = 0
  for _, k in ipairs(keys) do
    acc = acc + h[tostring(k)]
    if acc >= M.HOLD_SHARE * total - 1e-9 then return k, total end
  end
  return 300, total
end

--- lights: ready once some band has enough decisions about them. Returns the ids that just became Ready.
function M.lights_ready(m, t)
  local out = {}
  for k, d in pairs(m.devices) do
    if d.kind == "light" and d.state ~= "ready" then
      for _, b in pairs(m.bands) do
        for _, x in pairs(b.rooms) do
          local s = x.lights[k]
          if s and s.on + s.no >= M.LIGHT_SAMPLES then d.state = "ready"; d.ready_at = t end
        end
      end
      if d.state == "ready" then out[#out + 1] = tonumber(k) end
    end
  end
  return out
end

--- fade every count; drops what has faded to nothing. half: half-life in days
function M.fade(m, t, half)
  local days = (t - (m.faded_at or t)) / 86400
  if days <= 0 then return end
  local f = 0.5 ^ (days / (half or 30))
  local function scale(tbl)
    for k, v in pairs(tbl) do
      if type(v) == "number" then
        local n = v * f
        tbl[k] = n >= 0.05 and n or nil
      elseif type(v) == "table" then scale(v); if next(v) == nil then tbl[k] = nil end end
    end
  end
  for key, b in pairs(m.bands) do
    scale(b.moves)
    for r, x in pairs(b.rooms) do
      x.visits = x.visits * f
      scale(x.stay); scale(x.still); scale(x.off)
      for l, s in pairs(x.lights) do s.on = s.on * f; s.no = s.no * f; scale(s.lvl); if s.on + s.no < 0.05 then x.lights[l] = nil end end
      if x.visits < 0.05 and not next(x.lights) and not next(x.still) then b.rooms[r] = nil end
    end
  end
  m.faded_at = t
end

--- how long a room may be still before it counts as empty (s): the 90th percentile of its still gaps,
--- from this band when it has enough of them, else from every band, clamped to lo..hi
function M.timer(m, r, key, lo, hi, def)
  local h
  local b = m.bands[key]
  local x = b and b.rooms[r]
  if x and htotal(x.still) >= M.SAMPLES then h = x.still
  else
    h = {}
    for _, bb in pairs(m.bands) do local y = bb.rooms[r]; if y then for k, v in pairs(y.still) do h[k] = (h[k] or 0) + v end end end
    if htotal(h) < M.SAMPLES then h = nil end
  end
  local v = h and M.percentile(h, 0.9) or def or 300
  return math.max(lo or 120, math.min(hi or 1800, v)), h ~= nil
end

--- the rooms people go to next from `from` (having come from `prev`), most likely first:
--- { { room, p, n } }, from the last two rooms when that has 10 samples, else from `from` alone
function M.next_rooms(m, key, prev, from)
  local b = m.bands[key]
  if not b then return {}, 0, "none" end
  local function list(t)
    local total, out = 0, {}
    for _, v in pairs(t or {}) do total = total + v end
    for r, v in pairs(t or {}) do out[#out + 1] = { room = r, p = v / total, n = v } end
    table.sort(out, function(a, c) return a.p > c.p end)
    return out, total
  end
  if prev then
    local l, n = list(b.moves[prev .. ">" .. from])
    if n >= M.SAMPLES then return l, n, "two" end
  end
  local l, n = list(b.moves[from])
  return l, n, "one"
end

--- the lights people turn on in a room in a band: { { light, p, n, level } }
function M.links(m, key, r)
  local b = m.bands[key]
  local x = b and b.rooms[r]
  local out = {}
  if not x then return out end
  for k, s in pairs(x.lights) do
    local n = s.on + s.no
    local lvl, best = nil, -1
    for bk, v in pairs(s.lvl) do if v > best then best = v; lvl = tonumber(bk) * 10 end end
    out[#out + 1] = { light = tonumber(k) or k, p = n > 0 and s.on / n or 0, n = n, level = lvl, linked = n >= M.LIGHT_SAMPLES and s.on / n >= M.LINK }   -- k: a light id, or a scene's key
  end
  table.sort(out, function(a, c) return a.p > c.p end)
  return out
end

--- learning progress: of each room's visits, the share made in bands that have enough samples
function M.progress(m)
  local per, known_all, total_all = {}, 0, 0
  for _, b in pairs(m.bands) do
    for r, x in pairs(b.rooms) do
      local p = per[r] or { visits = 0, known = 0 }
      per[r] = p
      p.visits = p.visits + x.visits
      if x.visits >= M.SAMPLES then p.known = p.known + x.visits end
    end
  end
  for _, p in pairs(per) do
    p.share = p.visits > 0 and p.known / p.visits or 0
    known_all = known_all + p.known; total_all = total_all + p.visits
  end
  local home = total_all > 0 and known_all / total_all or 0
  return { home = home, rooms = per, visits = total_all, ready = home >= M.READY_PROGRESS and total_all >= M.READY_VISITS }
end

--- forget one room everywhere (its moves too)
function M.forget_room(m, r)
  for _, b in pairs(m.bands) do
    b.rooms[r] = nil
    for k, to in pairs(b.moves) do
      to[r] = nil
      if k == r or k:match("^" .. r:gsub("%p", "%%%0") .. ">") or k:match(">" .. r:gsub("%p", "%%%0") .. "$") or not next(to) then b.moves[k] = nil end
    end
  end
end

return M
