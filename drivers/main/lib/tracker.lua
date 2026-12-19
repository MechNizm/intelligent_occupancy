--[[
  Turns the raw events (motion on a sensor, a light's level and who changed it) into what people did, room by
  room, using the floorplan: which room someone is in, moves between rooms, how long a room stays still before
  someone moves again, and when a room has been left. The same code runs live and when relearning from the log.

  What it reports, to sink (all optional):
    sink.move(prev, from, to, t)            someone went from one room to the next through an opening
    sink.still(room, gap, t)                motion again in a room after gap seconds of none
    sink.leave(room, visit, t)              the room is empty; visit = { t0, last, on = { [light] = level },
                                            before = { [light] = true } (already on when they came in), lights }
    sink.off(room, light, gap, t)           a person turned a light off, gap seconds after the room's last motion
    sink.occupied(room, on, t)              the room became occupied (true) or vacant (false)
    sink.sensor(sensor, room, agree, t)     a motion start, whether another sensor in that room saw motion in the
                                            last 20 s (for a new sensor's learning)
    sink.hold(sensor, seconds, t)           a motion sensor cleared after showing motion this long (its hold time)
  timer(room, t) gives how long a room may stay still before it counts as empty. A room's dwell (seconds, from the
  floorplan's room.dwell in minutes) makes that at least so long. A room that stays occupied until they leave
  (room.until_exit, up to room.exit_max minutes) only empties on its timer once someone has been seen walking out:
  motion next door within MOVE_WINDOW of motion in it, or its door opening. Motion next door while it has been
  still is someone else; they're still sitting in there.
  hold(sensor) gives a motion sensor's learned hold time in seconds (nil: not known yet); a sensor's own hold in the
  floorplan wins. A sensor's clear then counts as motion that long before: a battery sensor that holds for 45 s
  clears 45 s after it last saw anyone, a wired sensor within a second or two.
]]
local T = {}

T.MOVE_WINDOW = 30     -- s: motion in the next room this soon after the last motion here is a move
T.LIGHT_WINDOW = 60    -- s: a light turned on this soon after motion in its room was turned on for that visit
T.AGREE_WINDOW = 20
T.EXIT_MAX = 240 * 60  -- s: a room that stays occupied until they leave does so at most this long by default
T.EXIT_SETTLE = 10     -- s: motion in it this soon after they walked out is them on the way out, not back in
T.DECLINE_WINDOW = 120   -- s: a light this driver turned on, turned off by a person this soon: not wanted
T.LEFT_DARK_S = 60     -- s: after a room is left dark, motion it only shares with the room next door doesn't count there
T.BUSY_MAX = 600       -- s: a sensor still showing motion counts as someone just there, for at most this long

--- fp: the floorplan (lib/floorplan.lua). levels: { [light id] = level } where the lights are now.
--- dwell(room, t): the room's dwell time (s) then, in place of the floorplan's room.dwell (optional: set by time of day)
function T.new(fp, sink, timer, levels, hold, dwell)
  local tr = { sink = sink or {}, timer = timer or function() return 300 end, holdf = hold or function() return nil end, hold_set = {}, seen = {}, cleared = {},
    covers = {}, rooms_of = {}, programmed = {}, adj = {}, names = {}, kind = {},
    occupied = {}, last = {}, visit = {}, active = {}, chosen = {}, also = {}, levels = {}, cur = nil, prev = nil, started = {},
    auto_lit = {}, auto_at = {} }   -- auto_lit: lights this driver turned on (Auto mode) that nobody has touched since: { [light] = level }
  -- rooms joined by openings or open plan (lib/floorplan.lua)
  tr.adj = require("lib.floorplan").graph(fp)
  tr.via, tr.dwell, tr.until_exit, tr.dwellf = {}, {}, {}, dwell
  for _, r in ipairs(fp.rooms) do
    tr.names[r.id] = r.name
    if tonumber(r.dwell) and tonumber(r.dwell) > 0 then tr.dwell[r.id] = tonumber(r.dwell) * 60 end
    if r.until_exit == true then tr.until_exit[r.id] = (tonumber(r.exit_max) or T.EXIT_MAX / 60) * 60 end
    if r.via and r.via ~= "" and type(r.via) == "string" and tr.adj[r.id] and tr.adj[r.id][r.via] then tr.via[r.id] = r.via end
  end
  local doors = {}
  for _, o in ipairs(fp.openings) do doors[o.id] = o end
  tr.door_of = {}
  for _, d in ipairs(fp.devices) do
    tr.kind[d.id] = d.kind
    if d.kind == "sensor" then
      tr.covers[d.id] = d.covers or {}
      if type(d.hold) == "number" and d.hold >= 0 then tr.hold_set[d.id] = d.hold end
    elseif d.kind == "contact" then
      -- a door reed: the two rooms its door joins; a contact in a room counts like a motion sensor there
      local o = d.opening and doors[d.opening]
      if o then tr.door_of[d.id] = { o.rooms[1], o.rooms[2] }
      elseif d.room and d.room ~= "" and type(d.room) == "string" then tr.covers[d.id] = { d.room } end
    elseif d.kind == "fan" then
      -- an extract fan isn't one of the room's lights: it only lengthens the room's vacancy time (lib/fans.lua)
    else
      local rs = {}
      if d.room and d.room ~= "" and tr.adj[d.room] then rs[#rs + 1] = d.room end
      for _, x in ipairs(d.shared or {}) do if tr.adj[x] then rs[#rs + 1] = x end end
      tr.rooms_of[d.id] = rs
      if d.programmed then tr.programmed[d.id] = true end
    end
  end
  -- Advanced Lighting scenes count like lights, under their key ("s<agent>_<id>"); "level" 100 while active
  local SC = require("lib.scenes")
  for _, x in ipairs(fp.scenes or {}) do
    local rs = {}
    if x.room and x.room ~= "" and tr.adj[x.room] then rs[#rs + 1] = x.room end
    for _, r in ipairs(x.shared or {}) do if tr.adj[r] then rs[#rs + 1] = r end end
    tr.rooms_of[SC.key(x.agent, x.id)] = rs
  end
  local seen = {}
  for _, cs in pairs(tr.covers) do for _, r in ipairs(cs) do seen[r] = true end end
  for r in pairs(tr.via) do if seen[r] then tr.via[r] = nil end end
  for r in pairs(tr.until_exit) do if not seen[r] then tr.until_exit[r] = nil end end   -- (no sensor: watched through)
  -- a room with no sensor of its own behind a door reed is watched through that door: it stays occupied until
  -- they come out (the door again, or motion next door), as a watched-through room does
  for _, rs in pairs(tr.door_of) do
    for i = 1, 2 do local r, other = rs[i], rs[3 - i]; if not seen[r] and not tr.via[r] then tr.via[r] = other end end
  end
  for id, v in pairs(levels or {}) do tr.levels[tonumber(id) or id] = tonumber(v) or 0 end
  return tr
end

local function call(tr, name, ...) local f = tr.sink[name]; if f then f(...) end end

local function lights_in(tr, room)
  local out = {}
  -- (not the lights the home's own programming switches: the driver leaves those alone)
  for id, rs in pairs(tr.rooms_of) do if not tr.programmed[id] then for _, r in ipairs(rs) do if r == room then out[#out + 1] = id end end end end
  return out
end

local function enter(tr, room, t)
  if tr.occupied[room] then return end
  tr.occupied[room] = true
  local before, auto = {}, {}
  for _, l in ipairs(lights_in(tr, room)) do
    -- (a light this driver lit ahead of them wasn't on "before": it was on for this visit)
    if tr.auto_lit[l] then auto[l] = tr.auto_lit[l] elseif (tr.levels[l] or 0) > 0 then before[l] = true end
  end
  tr.visit[room] = { t0 = t, last = t, on = {}, before = before, lights = lights_in(tr, room), auto = auto, declined = {} }
  call(tr, "occupied", room, true, t)
end

local function leave(tr, room, t)
  if not tr.occupied[room] then return end
  tr.occupied[room] = false
  local v = tr.visit[room]
  tr.visit[room] = nil
  if v then call(tr, "leave", room, v, t) end
  call(tr, "occupied", room, false, t)
  if tr.cur == room then tr.cur = nil end
end

--- the room is empty now (Auto mode: someone turned it dark and walked out, lib/auto.lua A.move), and motion there
--- before quiet_until is them on the way out: ignored. Safe to call from a sink callback.
function T.vacate(tr, room, t, quiet_until)
  if tr.visit[room] then tr.visit[room].walked_out = true end
  -- (0.6.20) left dark: for LEFT_DARK_S, a sensor that also covers this room (seeing them walk out next door)
  -- doesn't bring it back; motion counted in it does
  tr.left_dark = tr.left_dark or {}
  tr.left_dark[room] = t
  leave(tr, room, t)
  tr.quiet = tr.quiet or {}
  tr.quiet[room] = quiet_until
end

--- a motion sensor's hold time in seconds (0 for a contact, or while it isn't known)
function T.hold(tr, sensor)
  if tr.kind[sensor] ~= "sensor" then return 0 end
  return tr.hold_set[sensor] or tonumber(tr.holdf(sensor)) or 0
end

-- is a sensor still showing motion in this room? With t: only one that started at most BUSY_MAX ago (for moves;
-- a room stays occupied however long its sensor shows motion)
local function busy(tr, room, t)
  for s in pairs(tr.active) do
    if tr.chosen[s] == room and (not t or not tr.started[s] or t - tr.started[s] <= T.BUSY_MAX) then return true end
  end
  return false
end

--- is a sensor showing motion in room now: the room it chose, or (0.6.17) another room it covers. For keeping a
--- room occupied, not for moves (a sensor seeing two rooms can't tell which one they're in)
function T.sees(tr, room)
  for s in pairs(tr.active) do
    if tr.chosen[s] == room then return true end
    for _, r in ipairs(tr.also[s] or {}) do if r == room then return true end end
  end
  return false
end

-- was there motion in room just now (within MOVE_WINDOW, or a sensor there started showing it that recently)?
local function just_here(tr, room, t)
  local last = math.max(tr.last[room] or 0, tr.cleared[room] or 0)
  if last > 0 and t - last <= T.MOVE_WINDOW then return true end
  for s in pairs(tr.active) do if tr.chosen[s] == room and tr.started[s] and t - tr.started[s] <= T.MOVE_WINDOW then return true end end
  return false
end

-- rooms that stay occupied until they leave: someone was seen at their way out (motion in room next door, or
-- their door opening)
local function exits(tr, room, t)
  for r in pairs(tr.until_exit) do
    local v = tr.visit[r]
    if r ~= room and tr.occupied[r] and v and not v.exited and t - v.t0 > T.VIA_SETTLE
      and tr.adj[r] and tr.adj[r][room] and just_here(tr, r, t) then v.exited = t end
  end
end

-- someone is in room (motion just started there)
local function here(tr, room, t)
  local q = tr.quiet and tr.quiet[room]
  if q then if t < q then return end; tr.quiet[room] = nil end   -- (T.vacate: them on the way out)
  if tr.left_dark then tr.left_dark[room] = nil end
  exits(tr, room, t)
  local v0 = tr.visit[room]
  if v0 and v0.exited and t - v0.exited > T.EXIT_SETTLE then v0.exited = nil end   -- someone is still in there
  -- in a room watched through this one (or next to it)? Motion here means they've come out of it
  for r, via in pairs(tr.via) do
    if tr.occupied[r] and tr.visit[r] and t - tr.visit[r].t0 > T.VIA_SETTLE and (via == room or (tr.adj[r] and tr.adj[r][room])) then
      if tr.cur == r then call(tr, "move", tr.prev, r, room, t); tr.prev = r; tr.cur = room end
      tr.last[r] = t; tr.visit[r].last = t
      leave(tr, r, t)
    end
  end
  local cur = tr.cur
  if cur ~= room then
    -- a move: next door within MOVE_WINDOW of the last motion here, or of its sensor clearing (as before hold times
    -- were known: the window was always measured from the clear), or while a sensor here still shows motion (a
    -- battery sensor reports nothing new during its hold, so its first report can be well over MOVE_WINDOW ago)
    local last = math.max(tr.last[cur or ""] or 0, tr.cleared[cur or ""] or 0)
    if cur and tr.adj[cur] and tr.adj[cur][room] and ((last > 0 and t - last <= T.MOVE_WINDOW) or busy(tr, cur, t)) then
      call(tr, "move", tr.prev, cur, room, t)
      tr.prev = cur
    else
      tr.prev = nil
    end
    tr.cur = room
  end
  if tr.occupied[room] and tr.last[room] and t - tr.last[room] > 5 then call(tr, "still", room, t - tr.last[room], t) end
  enter(tr, room, t)
  tr.last[room] = t
  if tr.visit[room] then tr.visit[room].last = t; tr.visit[room].shared = nil end
end

-- (0.6.17) a sensor that covers more than one room: motion counts in its other rooms too, so their lights come on
-- and stay on. Only the room it chose is used for moves; a visit begun this way is marked shared (nobody may be in
-- there) and isn't learned from unless someone switches a light there or motion is seen there by itself
local function also_here(tr, room, t)
  local ld = tr.left_dark and tr.left_dark[room]
  if ld and t - ld < T.LEFT_DARK_S then return end
  local q = tr.quiet and tr.quiet[room]
  if q then if t < q then return end; tr.quiet[room] = nil end
  if not tr.occupied[room] then
    enter(tr, room, t)
    if tr.visit[room] then tr.visit[room].shared = true end
  end
  tr.last[room] = t
  if tr.visit[room] then tr.visit[room].last = t end
end

function T.motion(tr, t, sensor, on)
  local covers = tr.covers[sensor]
  if not covers or #covers == 0 then return end
  if on then
    if tr.active[sensor] then return end
    tr.active[sensor] = true
    -- a sensor seeing more than one room: the one someone is in already, or one next to it
    local room = covers[1]
    for _, r in ipairs(covers) do if r == tr.cur then room = r end end
    if room ~= tr.cur and tr.cur then for _, r in ipairs(covers) do if tr.adj[tr.cur] and tr.adj[tr.cur][r] then room = r; break end end end
    tr.chosen[sensor] = room
    local also = {}
    for _, r in ipairs(covers) do if r ~= room then also[#also + 1] = r end end
    tr.also[sensor] = #also > 0 and also or nil
    -- did another sensor covering this room see motion just now?
    local agree, others = false, false
    for s, cs in pairs(tr.covers) do
      if s ~= sensor then for _, r in ipairs(cs) do if r == room then
        others = true
        if tr.active[s] or (tr.started[s] and t - tr.started[s] <= T.AGREE_WINDOW) or (tr.seen[s] and t - tr.seen[s] <= T.AGREE_WINDOW) then agree = true end
      end end end
    end
    tr.started[sensor] = t
    here(tr, room, t)
    for _, r in ipairs(also) do also_here(tr, r, t) end
    call(tr, "sensor", sensor, room, others and agree or nil, t)
  else
    if not tr.active[sensor] then return end
    tr.active[sensor] = nil
    -- when it last saw someone: its hold time before the clear (but not before the motion started)
    local start = tr.started[sensor]
    local seen = t
    if start then
      if tr.kind[sensor] == "sensor" then call(tr, "hold", sensor, t - start, t) end
      seen = math.max(start, t - T.hold(tr, sensor))
    end
    tr.seen[sensor] = seen
    local room = tr.chosen[sensor]
    if room then tr.cleared[room] = t end
    local rs = { room }
    for _, r in ipairs(tr.also[sensor] or {}) do rs[#rs + 1] = r end
    for _, r in ipairs(rs) do
      if tr.occupied[r] then
        tr.last[r] = math.max(tr.last[r] or seen, seen)
        if tr.visit[r] then tr.visit[r].last = math.max(tr.visit[r].last or seen, seen) end
      end
    end
    tr.also[sensor] = nil
  end
end

T.VIA_SETTLE = 15     -- s: motion next door this soon after they went in is them going in, not coming out
T.VIA_WINDOW = 90     -- s: a light turned on in a watched-through room this soon after motion next door
T.VIA_MAX = 3600      -- s: and the room counts as occupied at most this long without anything else happening

function T.light(tr, t, light, level, prev, who)
  level, prev = tonumber(level) or 0, tonumber(prev) or tr.levels[light] or 0
  tr.levels[light] = level
  if who == "driver" then
    -- this driver switched it (Auto mode): not evidence by itself. A light it turned on during a visit counts as
    -- wanted at that level unless someone turns it off again during the visit (lib/model.lua M.wanted)
    tr.auto_lit[light] = level > 0 and level or nil
    tr.auto_at[light] = t
    for _, room in ipairs(tr.rooms_of[light] or {}) do
      local v = tr.visit[room]
      if v and level > 0 then
        v.auto = v.auto or {}; v.auto[light] = level; v.before[light] = nil
        -- (at a level set by hand: it keeps the light linked, but isn't learned as the level people want)
        v.auto_set = v.auto_set or {}; v.auto_set[light] = (tr.hand and tr.hand[light]) or nil
      end
    end
    return
  end
  if tr.auto_lit[light] then
    tr.auto_lit[light] = nil
    if who == "person" and level == 0 and t - (tr.auto_at[light] or 0) <= T.DECLINE_WINDOW then
      -- someone turned off a light this driver had just turned on: not wanted on this visit (later, on the way
      -- out, it was used)
      for _, room in ipairs(tr.rooms_of[light] or {}) do
        local v = tr.visit[room]
        if v and v.auto and v.auto[light] then v.declined = v.declined or {}; v.declined[light] = true end
      end
    end
  end
  if who ~= "person" or tr.programmed[light] then return end   -- (also old log entries, from before it was marked)
  for _, room in ipairs(tr.rooms_of[light] or {}) do
    local via = tr.via[room]
    if via and level > 0 and prev == 0 and not tr.occupied[room] and tr.last[via] and t - tr.last[via] <= T.VIA_WINDOW then
      -- someone came through the room next door and switched this room's light on: they are in here
      if tr.cur and tr.cur ~= room and tr.adj[tr.cur] and tr.adj[tr.cur][room] then call(tr, "move", tr.prev, tr.cur, room, t); tr.prev = tr.cur end
      tr.cur = room
      enter(tr, room, t)
      tr.visit[room].before[light] = nil   -- this light was off until just now: they turned it on for this visit
      tr.last[room] = t
    end
  end
  for _, room in ipairs(tr.rooms_of[light] or {}) do
    local v = tr.visit[room]
    if level > 0 then
      -- turned on (or changed) during a visit: what they wanted in this room
      if v and tr.last[room] and t - tr.last[room] <= T.LIGHT_WINDOW then v.on[light] = level; v.shared = nil end
    elseif prev > 0 then
      -- (turned off on the way out still counts as turned on for this visit)
      if tr.last[room] then call(tr, "off", room, light, t - tr.last[room], t) end
      if tr.via[room] and tr.occupied[room] then
        -- the last light off in a watched-through room: they're on their way out
        local any = false
        for _, l in ipairs(lights_in(tr, room)) do if (tr.levels[l] or 0) > 0 then any = true end end
        if not any then tr.last[room] = t; tr.visit[room].last = t; leave(tr, room, t) end
      end
    end
  end
end

--- a scene was run (on = true) or went off; who as for lights (person | quiet)
function T.scene(tr, t, key, on, who)
  T.light(tr, t, key, on and 100 or 0, tr.levels[key] or 0, who)
end

--- a contact opened (open = true) or closed. On a door, opening it means someone is going through: from the room
--- they're in to the one on the other side. In a room, it counts like that room's motion sensor.
function T.contact(tr, t, id, open)
  local rs = tr.door_of[id]
  if not rs then T.motion(tr, t, id, open) return end
  if not open then return end
  local a, b = rs[1], rs[2]
  for _, r in ipairs({ a, b }) do
    local v = tr.visit[r]
    if tr.until_exit[r] and tr.occupied[r] and v and not v.exited and t - v.t0 > T.VIA_SETTLE then v.exited = t end
  end
  local to
  if tr.cur == a then to = b elseif tr.cur == b then to = a
  elseif tr.occupied[a] and not tr.occupied[b] then to = b
  elseif tr.occupied[b] and not tr.occupied[a] then to = a end
  if not to then return end
  local from = tr.cur
  if tr.occupied[to] and tr.via[to] and tr.cur == to then return end
  -- out of a room watched through this door: they've left it
  if from and tr.via[from] and tr.occupied[from] then
    call(tr, "move", tr.prev, from, to, t); tr.prev = from; tr.cur = to
    tr.last[from] = t; if tr.visit[from] then tr.visit[from].last = t end
    leave(tr, from, t)
    enter(tr, to, t); tr.last[to] = t
    return
  end
  if from and tr.last[from] then tr.last[from] = math.max(tr.last[from], t - T.MOVE_WINDOW + 1) end   -- the door counts as being just there
  local was = tr.cur
  tr.cur = from
  -- the move itself, as motion on the far side would make it
  if was and tr.adj[was] and tr.adj[was][to] then call(tr, "move", tr.prev, was, to, t); tr.prev = was end
  tr.cur = to
  if tr.occupied[to] and tr.last[to] and t - tr.last[to] > 5 then call(tr, "still", to, t - tr.last[to], t) end
  enter(tr, to, t)
  tr.last[to] = t
  if tr.visit[to] then tr.visit[to].last = t end
end

--- every few seconds: rooms still long enough are empty
function T.tick(tr, t)
  for room, occ in pairs(tr.occupied) do
    -- a watched-through room has no sensor to keep it occupied: it stays until they come out (or VIA_MAX)
    local limit = tr.via[room] and T.VIA_MAX or math.max(tr.timer(room, t), (tr.dwellf and tr.dwellf(room, t)) or tr.dwell[room] or 0)
    local v = tr.visit[room]
    if tr.until_exit[room] and v and not v.exited then limit = math.max(limit, tr.until_exit[room]) end
    if occ and not T.sees(tr, room) and tr.last[room] and t - tr.last[room] > limit then leave(tr, room, t) end
  end
end

--- one event from the log (or live)
function T.event(tr, ev)
  T.tick(tr, ev.t)   -- rooms that went empty before this
  if ev.s then T.motion(tr, ev.t, tonumber(ev.s), ev.m == 1 or ev.m == true)
  elseif ev.l then T.light(tr, ev.t, tonumber(ev.l), ev.v, ev.p, ev.w)
  elseif ev.sc then T.scene(tr, ev.t, ev.sc, ev.a == 1, ev.w)
  elseif ev.c then T.contact(tr, ev.t, tonumber(ev.c), ev.o == 1) end
end

function T.occupied_rooms(tr)
  local out = {}
  for r, on in pairs(tr.occupied) do if on then out[#out + 1] = r end end
  table.sort(out)
  return out
end

return T
