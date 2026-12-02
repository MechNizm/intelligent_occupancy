--[[
  Auto mode: what Shadow mode works out (lib/shadow.lua), done. Shadow keeps running alongside, so the report goes
  on scoring it.

    - Light ahead: at each move, the rooms predicted next (each room's Light ahead slider sets how sure it must be,
      SH.threshold) get their linked lights at the path level, so they walk into a lit room.
    - Wrong: when they move on and a room lit ahead is no longer predicted from where they are now, and nobody is
      in it, it goes off again. A room lit ahead that nobody reaches within the hold time goes off too.
    - In the room: its linked lights go to their usual level (from the path level, or from off).
    - Empty: when a room has been still for its vacancy time, its lights go off (Turn Off Empty Rooms).
  Only lights it still has as it set them are turned off as wrong: one a person has touched since is theirs.
  A light shared with another room is left on while that room is occupied. Rooms whose automatic control is off
  (lib/control.lua) are left alone.

  st = { ahead = { [room] = { t, from, lights = { [light] = true } } },
         lit = { [light] = { room, level, t, why = "ahead" | "visit" } } }
  env (from the driver):
    send(light, level)        switch a light (0 = off); marks it as this driver's (lib/recorder.lua)
    level(light) -> level     where it is now
    occupied(room) -> bool
    rooms_of(light) -> { room ids }
    hold_s                    how long a room lit ahead waits for them
    off_empty                 turn off rooms that empty
    count(field, t)           day stats: ahead (rooms lit ahead), ahead_used (walked into), ahead_off (turned off
                              unused), auto_on, auto_off
    note(item)                recent decisions (the Shadow report's list)
]]
local SH = require("lib.shadow")

local A = {}

function A.new() return { ahead = {}, lit = {} } end

-- is the light also in another room someone is in?
local function busy_elsewhere(env, light, room)
  for _, r in ipairs(env.rooms_of(light) or {}) do if r ~= room and env.occupied(r) then return true end end
  return false
end

local function turn_on(st, env, room, light, level, why, t)
  env.send(light, level)
  st.lit[light] = { room = room, level = level, t = t, why = why }
end

local function off_ahead(st, env, room, t, why)
  local a = st.ahead[room]
  if not a then return end
  st.ahead[room] = nil
  local off = {}
  for l in pairs(a.lights) do
    local x = st.lit[l]
    if x and x.why == "ahead" and x.room == room and not busy_elsewhere(env, l, room) then
      env.send(l, 0); st.lit[l] = nil; off[#off + 1] = l
    end
  end
  env.count("ahead_off", t)
  if #off > 0 then env.note({ t = t, kind = "ahead_off", room = room, why = why, lights = off }) end
end

--- someone moved into `to`; pending: what Shadow mode now predicts from there (SH.move's st.pending)
function A.move(st, env, model, ctx, to, pending, t)
  local rooms = (pending and pending.from == to) and pending.rooms or {}
  local want = {}
  if #rooms > 0 then
    for _, x in ipairs(SH.path(nil, model, ctx, rooms, t)) do
      want[x.room] = want[x.room] or {}
      want[x.room][x.light] = x.level
    end
  end
  -- rooms lit ahead that aren't expected any more from here, and nobody is in: it got them wrong
  -- (not the room they've just walked into: that's a visit now)
  for room in pairs(st.ahead) do
    if room ~= to and not want[room] and not env.occupied(room) then off_ahead(st, env, room, t, "wrong") end
  end
  for room, lights in pairs(want) do
    if room ~= to then
      local a = st.ahead[room]
      local new = a == nil
      a = a or { lights = {} }
      a.t, a.from = t, to
      local lit = {}
      for l, lv in pairs(lights) do
        if (env.level(l) or 0) == 0 then turn_on(st, env, room, l, lv, "ahead", t); a.lights[l] = true; lit[#lit + 1] = l end
      end
      if next(a.lights) then
        st.ahead[room] = a
        if new then env.count("ahead", t) end
        if #lit > 0 then env.note({ t = t, kind = "ahead", room = room, from = to, lights = lit }) end
      end
    end
  end
end

--- someone came into a room: its linked lights to their usual level (unless a person set them already)
function A.enter(st, env, model, ctx, room, t)
  if st.ahead[room] then st.ahead[room] = nil; env.count("ahead_used", t) end
  if ctx.held and ctx.held(room) then return end
  local on = {}
  for _, x in ipairs(SH.lights(model, ctx.band(t), room, ctx.skip)) do
    local cur = env.level(x.light) or 0
    local mine = st.lit[x.light]
    if (cur == 0 or (mine and mine.why == "ahead")) and cur < x.level then
      turn_on(st, env, room, x.light, x.level, "visit", t); on[#on + 1] = x.light
    elseif mine and mine.why == "ahead" then mine.why = "visit"; mine.room = room end
  end
  if #on > 0 then env.count("auto_on", t); env.note({ t = t, kind = "auto_on", room = room, lights = on }) end
end

--- the room has been still for its vacancy time: its lights off
function A.leave(st, env, ctx, room, visit, t)
  st.ahead[room] = nil
  if not env.off_empty or (ctx.held and ctx.held(room)) then return end
  local off = {}
  for _, l in ipairs(visit.lights or {}) do
    if (env.level(l) or 0) > 0 and not busy_elsewhere(env, l, room) then env.send(l, 0); st.lit[l] = nil; off[#off + 1] = l end
  end
  if #off > 0 then env.count("auto_off", t); env.note({ t = t, kind = "auto_off", room = room, lights = off }) end
end

--- every few seconds: rooms lit ahead that nobody reached in time
function A.tick(st, env, t)
  for room, a in pairs(st.ahead) do
    if t - a.t > (env.hold_s or 120) and not env.occupied(room) then off_ahead(st, env, room, t, "timeout") end
  end
end

--- a person (or a scene, or programming) changed a light: it's theirs now
function A.touched(st, light) st.lit[light] = nil end

return A
