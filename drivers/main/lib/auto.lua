--[[
  Auto mode: what Shadow mode works out (lib/shadow.lua), done. Shadow keeps running alongside, so the report goes
  on scoring it.

    - Light ahead: at each move, the rooms predicted next (each room's Light ahead slider sets how sure it must be,
      SH.threshold) get their linked lights at the path level, so they walk into a lit room. Lights that are only
      switches are skipped unless Path Lights on Switches allows them.
    - Unused: when they move on and a room lit ahead is no longer predicted from where they are now, and nobody is
      in it, it goes off again. A room lit ahead that nobody reaches within the Path Timeout goes off too.
    - In the room: its linked lights go to their usual level (from the path level, or from off).
    - Empty: when a room has been still for its vacancy time, the lights this driver turned on there (every light,
      with the room's "Vacancy applies to all lights") dim to half for the Warning Time, then go off. Motion during
      the warning brings them back and lengthens the room's timer (boost: the driver's vacancy_timer reads it).
  Rules (spec, Auto mode):
    - Manual override: a person changing a light in a room puts the room on hold for the Hold Time, or until it is
      vacant. A light turned off by hand in an occupied room holds the room until it is vacant. On hold the driver
      neither turns lights on nor off there.
    - Manual Off Delay (quiet_s, from 0.4.8): a light turned off, not by this driver, keeps its rooms' lights from
      being turned on again (visit, light ahead, back during a warning) for quiet_s seconds, so motion on the way out
      doesn't bring them back. Seen as the light changes, before the change is tagged (lib/recorder.lua), so motion
      in the second or two before the tag can't slip through. And when someone walks out of a room within
      WALK_OUT_S of turning it dark (every light in it off), the visit ends there (the driver calls TR.vacate):
      the hold ends, and their next motion there after the delay is a new visit, with the lights on as usual.
      0 turns both off.
    - Never off in a room with motion in the last OFF_GUARD seconds.
    - Night mode rooms (bedrooms unless set): no automatic on in the night bands (night, late), and no vacancy off
      for lights a person turned on.
    - After-dark rooms (outside rooms unless set): nothing turned on between sunrise and sunset.
    - Each room's Automation: full, off_only (no automatic on), on_only (no automatic off), none.
    - Pause (the whole home): nothing turned on or off. Rooms whose automatic control is off are left alone.
  A light shared with another room is left on while that room is occupied.

  st = { ahead = { [room] = { t, from, lights = { [light] = true } } },
         lit = { [light] = { room, level, t, why = "ahead" | "visit" } }   -- as it set them, untouched since
         mine = { [light] = true }        -- it turned them on, and nobody has turned them off since
         hold = { [room] = { t, until_t (nil: until vacant), why = "changed" | "dark" } },
         warn = { [room] = { t, levels = { [light] = level before the dim } } },
         boost = { [room] = n },          -- times someone came back during a warning since the room last went off
         off_at = { [room] = t },         -- a light there was last turned off, not by this driver (Manual Off Delay)
         walked = { [room] = t } }        -- they walked out of it, just after turning it dark (the visit ended)
  env (from the driver):
    send(light, level, set)     switch a light (0 = off); marks it as this driver's (lib/recorder.lua); set: the level
                                was set by hand (Insights, Rooms), so the visit doesn't learn it as a wanted level
    level(light) -> level       where it is now
    occupied(room) -> bool
    rooms_of(light) -> { room ids }
    room(room) -> { automation, vacancy_all, night, after_dark }   the room's settings (defaults already applied)
    paused() -> bool
    night_band(t) -> bool       the night bands (night, late)
    dark(t) -> bool             between sunset and sunrise
    motion_age(room, t) -> seconds since motion there (nil: none seen)
    skip_path(light) -> bool    not used as a path light (a switch, unless allowed)
    is_switch(light) -> bool    on or off only (it can't dim for the warning)
    path_s, hold_s, warn_s, off_empty   the Path Timeout, Hold Time and Warning Time (s); Turn Off Empty Rooms
    quiet_s                     the Manual Off Delay (s; 0: off)
    room_lights(room) -> { light ids }   the room's lights (those of its current visit)
    override(room)              a person took over a room (the Override Detected event)
    why(room, reason, t)        (optional) someone came into a room and no light was turned on: why not. reason is
                                text, or "unlinked": no light is linked to the room at this time of day yet
    why_on(room, reason, t, lights)   (optional) a room is empty and lights in it stay on: why. reason is text with
                                lights a list of light ids, or "lights" with lights a list of { light, why = "shared"
                                (also lights a room someone is in) | "not_mine" (not turned on by this driver) |
                                "night" (a person's, in a night mode room) }
    count(field, t)             day stats: ahead, ahead_used, ahead_off, auto_on, auto_off, warned, came_back, holds
    note(item)                  recent decisions (the Shadow report's list)
]]
local SH = require("lib.shadow")

local A = {}
A.OFF_GUARD = 60      -- s: never turn lights off in a room with motion this recently
A.BOOST_MAX = 3
A.ALREADY_ON = "its linked lights are already on"   -- (A.enter's why: the room isn't dark)
A.WALK_OUT_S = 60     -- s: a move out of a room this soon after it was turned dark is someone leaving it

function A.new() return { ahead = {}, lit = {}, mine = {}, hold = {}, warn = {}, boost = {}, off_at = {} } end

--- a light went off, not by this driver (as it happens, before it's tagged): its rooms stay dark for quiet_s
function A.light_off(st, env, light, t)
  if not env or (env.quiet_s or 0) <= 0 then return end
  st.off_at = st.off_at or {}
  for _, room in ipairs(env.rooms_of(light) or {}) do st.off_at[room] = t end
end
--- is the room in its Manual Off Delay?
function A.quiet(st, env, room, t)
  local o = st.off_at and st.off_at[room]
  return o ~= nil and t - o < (env.quiet_s or 0)
end

local function policy(env, room) return env.room(room) or { automation = "full" } end

--- is the room on hold (a person took over)? Ends at its time.
function A.held(st, room, t)
  local h = st.hold[room]
  if h and h.until_t and t >= h.until_t then st.hold[room] = nil; h = nil end
  return h ~= nil
end

-- may it turn lights on in a room? false, and why not (for the log: A.enter's env.why)
local function may_on(st, env, ctx, room, t)
  if env.paused() then return false, "automation is paused" end
  if ctx.held and ctx.held(room) then return false, "automatic control is off for this room" end
  if A.held(st, room, t) then return false, "on hold: a light there was changed by hand" end
  if A.quiet(st, env, room, t) then return false, "Manual Off Delay: a light there was just turned off by hand" end
  local p = policy(env, room)
  if p.automation ~= "full" and p.automation ~= "on_only" then return false, "its Automation is set to " .. tostring(p.automation) end
  if p.after_dark and not env.dark(t) then return false, "after dark only, and it isn't dark" end
  return true
end

-- may it turn lights off in a room? false, and why not (for the log: env.why_on)
local function may_off(st, env, ctx, room, t)
  if env.paused() then return false, "automation is paused" end
  if ctx.held and ctx.held(room) then return false, "automatic control is off for this room" end
  if A.held(st, room, t) then return false, "on hold: a light there was changed by hand" end
  local p = policy(env, room)
  if p.automation ~= "full" and p.automation ~= "off_only" then return false, "its Automation is set to " .. tostring(p.automation) end
  local age = env.motion_age(room, t)
  if age and age < A.OFF_GUARD then return false, string.format("motion there %d s ago (nothing is turned off within %d s of motion)", math.floor(age + 0.5), A.OFF_GUARD) end
  return true
end

-- is the light also in another room someone is in?
local function busy_elsewhere(env, light, room)
  for _, r in ipairs(env.rooms_of(light) or {}) do if r ~= room and env.occupied(r) then return true end end
  return false
end

local function turn_on(st, env, room, light, level, why, t, set)
  env.send(light, level, set)   -- (set: a level chosen by hand, not learned from)
  st.lit[light] = { room = room, level = level, t = t, why = why }
  st.mine[light] = true
end
local function turn_off(st, env, light)
  env.send(light, 0)
  st.lit[light] = nil; st.mine[light] = nil
end

local function off_ahead(st, env, ctx, room, t, why)
  local a = st.ahead[room]
  if not a then return end
  local age = env.motion_age(room, t)
  if env.paused() or (age and age < A.OFF_GUARD) then return end
  st.ahead[room] = nil
  local off = {}
  for l in pairs(a.lights) do
    local x = st.lit[l]
    if x and x.why == "ahead" and x.room == room and not busy_elsewhere(env, l, room) then turn_off(st, env, l); off[#off + 1] = l end
  end
  env.count("ahead_off", t)
  if #off > 0 then env.note({ t = t, kind = "ahead_off", room = room, why = why, lights = off }) end
end

--- someone moved from `from` into `to`; pending: what Shadow mode now predicts from there (SH.move's st.pending).
--- Returns true when they walked out of `from` just after turning it dark: the driver ends that visit (TR.vacate).
function A.move(st, env, model, ctx, to, pending, t, from)
  local walked = false
  local o = from and st.off_at and st.off_at[from]
  if o and from ~= to and (env.quiet_s or 0) > 0 and t - o <= A.WALK_OUT_S then
    walked = true
    for _, l in ipairs(env.room_lights and env.room_lights(from) or {}) do if (env.level(l) or 0) > 0 then walked = false end end
  end
  local rooms = (pending and pending.from == to) and pending.rooms or {}
  local want = {}
  if #rooms > 0 then
    for _, x in ipairs(SH.path(nil, model, ctx, rooms, t)) do
      if not env.skip_path(x.light) and may_on(st, env, ctx, x.room, t) then
        want[x.room] = want[x.room] or {}
        want[x.room][x.light] = x.level
      end
    end
  end
  -- rooms lit ahead that aren't expected any more from here, and nobody is in: it got them wrong
  -- (not the room they've just walked into: that's a visit now)
  for room in pairs(st.ahead) do
    if room ~= to and not want[room] and not env.occupied(room) then off_ahead(st, env, ctx, room, t, "wrong") end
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
  if walked then st.walked = st.walked or {}; st.walked[from] = t; env.note({ t = t, kind = "walked_out", room = from }) end
  return walked
end

--- why it wouldn't turn lights on in a room someone is in now (nil: nothing stops it; then it's down to what is linked)
function A.blocked(st, env, ctx, room, t)
  local ok, no = may_on(st, env, ctx, room, t)
  if not ok then return no end
  local p = policy(env, room)
  if p.night and env.night_band(t) then return "night mode room, at night" end   -- path lights only
  return nil
end

--- someone came into a room: back from a warning, or its linked lights to their usual level
function A.enter(st, env, model, ctx, room, t)
  if st.ahead[room] then st.ahead[room] = nil; env.count("ahead_used", t) end
  local function why(reason) if env.why then env.why(room, reason, t) end end
  local w = st.warn[room]
  if w and A.quiet(st, env, room, t) then return why("a light was turned off by hand during the warning") end   -- no coming back
  if w then
    -- motion during the warning: back as they were, and the room waits longer next time
    st.warn[room] = nil
    st.boost[room] = math.min(A.BOOST_MAX, (st.boost[room] or 0) + 1)
    for l, lv in pairs(w.levels) do env.send(l, lv) end
    env.count("came_back", t)
    env.note({ t = t, kind = "came_back", room = room })
  end
  local no = A.blocked(st, env, ctx, room, t)
  if no then return why(no) end
  local on = {}
  local linked = SH.lights(model, ctx.band(t), room, ctx.skip, ctx.over, ctx.sets)
  if #linked == 0 then return why("unlinked") end   -- (the driver lists what has been learned so far)
  for _, x in ipairs(linked) do
    local cur = env.level(x.light) or 0
    local mine = st.lit[x.light]
    if (cur == 0 or (mine and mine.why == "ahead")) and cur < x.level then
      turn_on(st, env, room, x.light, x.level, "visit", t, x.set); on[#on + 1] = x.light
    elseif mine and mine.why == "ahead" then mine.why = "visit"; mine.room = room end
  end
  if #on > 0 then env.count("auto_on", t); env.note({ t = t, kind = "auto_on", room = room, lights = on })
  else why(A.ALREADY_ON) end
end

-- the lights a vacancy turns off: those it turned on, or all with Vacancy applies to all lights (not, in a night
-- mode room, ones a person turned on)
-- and the lights left on, each with why: { { light, why = "shared" | "not_mine" | "night" } }
local function vacancy_lights(st, env, room, lights)
  local p = policy(env, room)
  local out, kept = {}, {}
  for _, l in ipairs(lights or {}) do
    if (env.level(l) or 0) > 0 then
      if busy_elsewhere(env, l, room) then kept[#kept + 1] = { light = l, why = "shared" }
      elseif st.mine[l] or (p.vacancy_all and not p.night) then out[#out + 1] = l
      else kept[#kept + 1] = { light = l, why = (p.vacancy_all and p.night) and "night" or "not_mine" } end
    end
  end
  return out, kept
end
-- the room's lights that are on
local function lit(env, lights)
  local out = {}
  for _, l in ipairs(lights or {}) do if (env.level(l) or 0) > 0 then out[#out + 1] = l end end
  return out
end
-- the room is empty and some of its lights stay on: say why (env.why_on: the log, and "stayed on" in the lists)
local function stayed_on(env, room, t, reason, lights)
  if env.why_on then env.why_on(room, reason, t, lights) end
end

local function finish_off(st, env, room, lights, t)
  local off = {}
  for _, l in ipairs(lights) do if (env.level(l) or 0) > 0 and not busy_elsewhere(env, l, room) then turn_off(st, env, l); off[#off + 1] = l end end
  st.boost[room] = nil
  if #off > 0 then env.count("auto_off", t); env.note({ t = t, kind = "auto_off", room = room, lights = off }) end
end

--- the room has been still for its vacancy time: the hold ends; its lights dim for the warning, then go off
function A.leave(st, env, ctx, room, visit, t)
  st.ahead[room] = nil
  st.hold[room] = nil   -- a hold lasts until the room is vacant
  local on = lit(env, visit.lights)
  if #on == 0 then return end   -- (dark already: nothing to say)
  if not env.off_empty then return stayed_on(env, room, t, "Turn Off Empty Rooms is off", on) end
  local ok, no = may_off(st, env, ctx, room, t)
  if not ok then return stayed_on(env, room, t, no, on) end
  local list, kept = vacancy_lights(st, env, room, visit.lights)
  if #kept > 0 then stayed_on(env, room, t, "lights", kept) end
  if #list == 0 then return end
  if (env.warn_s or 0) <= 0 then return finish_off(st, env, room, list, t) end
  local levels = {}
  for _, l in ipairs(list) do
    local lv = env.level(l) or 0
    levels[l] = lv
    -- (a switch can't dim: it stays on through the warning)
    if not env.is_switch(l) then env.send(l, math.max(1, math.floor(lv / 2 + 0.5))) end
  end
  st.warn[room] = { t = t, levels = levels }
  env.count("warned", t)
  env.note({ t = t, kind = "warn", room = room, lights = list })
end

--- every few seconds: holds that ended, rooms lit ahead that nobody reached, warnings that ran out
function A.tick(st, env, ctx, t)
  for room in pairs(st.hold) do A.held(st, room, t) end
  for room, a in pairs(st.ahead) do
    if t - a.t > (env.path_s or 45) and not env.occupied(room) then off_ahead(st, env, ctx, room, t, "timeout") end
  end
  for room, w in pairs(st.warn) do
    if t - w.t >= (env.warn_s or 0) then
      st.warn[room] = nil
      local ok, no = may_off(st, env, ctx, room, t)
      if not env.occupied(room) and ok then
        local list = {}
        for l in pairs(w.levels) do list[#list + 1] = l end
        finish_off(st, env, room, list, t)
      elseif not env.occupied(room) then
        local list = {}
        for l in pairs(w.levels) do if (env.level(l) or 0) > 0 then list[#list + 1] = l end end
        if #list > 0 then stayed_on(env, room, t, "after the warning: " .. no, list) end
      end
    end
  end
end

--- someone (or a scene, or programming) changed a light. A person's change puts its rooms on hold.
--- who: the recorder's tag (person, quiet, scene, programmed)
--- Returns the rooms whose visit ends (0.6.20): turned dark by hand while occupied, in a room set to end it there
--- (TR.vacate: the next motion after the Manual Off Delay is a new visit, and turns its lights on again)
function A.touched(st, env, light, level, who, t)
  local ends = {}
  st.lit[light] = nil
  if (level or 0) == 0 then st.mine[light] = nil end
  if who ~= "person" or not env then return ends end
  for _, room in ipairs(env.rooms_of(light) or {}) do
    -- (turned dark and walked out before this change was tagged: that visit is over, no hold)
    local gone = (level or 0) == 0 and st.walked and st.walked[room] and st.walked[room] >= t
    if policy(env, room).automation ~= "none" and not gone then
      local occ = env.occupied(room)
      local h = st.hold[room]
      local dark = (level or 0) == 0
      if dark then for _, l in ipairs(env.room_lights and env.room_lights(room) or {}) do if (env.level(l) or 0) > 0 then dark = false end end end
      -- (a Manual Off Delay of 0 turns this off, as it does the walk-out: no time to leave before motion counts)
      if dark and occ and policy(env, room).dark_ends and (env.quiet_s or 0) > 0 then
        -- turned dark by hand: that visit is over (no hold); the driver ends it, and the next one lights it again
        st.hold[room], st.warn[room], st.ahead[room] = nil, nil, nil
        ends[#ends + 1] = room
        env.note({ t = t, kind = "dark_end", room = room })
      -- off by hand in an occupied room: held (dark) until vacant; otherwise for the Hold Time, or until vacant
      elseif (level or 0) == 0 and occ then st.hold[room] = { t = t, why = "dark" }
      elseif not (h and h.until_t == nil) then st.hold[room] = { t = t, until_t = t + (env.hold_s or 1800), why = "changed" } end
      if st.hold[room] then st.warn[room] = nil; st.ahead[room] = nil end
      if not h and st.hold[room] then env.count("holds", t); env.note({ t = t, kind = "hold", room = room, why = st.hold[room].why }); env.override(room) end
    end
  end  return ends
end

--- a room's settings with the defaults: night mode for bedrooms, after dark for outside rooms
function A.room_policy(r)
  if not r then return { automation = "full" } end
  local auto = ({ full = true, off_only = true, on_only = true, none = true })[r.automation] and r.automation or "full"
  local night = r.night
  if type(night) ~= "boolean" then night = r.type == "bedroom" end
  local dark = r.after_dark
  if type(dark) ~= "boolean" then dark = r.type == "outside" end
  -- (0.6.20) turned dark by hand: the visit ends (true), or it stays dark until the room is empty (false); bedrooms
  -- stay dark unless set, so someone who turned the lights off to sleep doesn't get them back when they move
  local ends = r.dark_ends
  if type(ends) ~= "boolean" then ends = r.type ~= "bedroom" end
  return { automation = auto, vacancy_all = r.vacancy_all == true, night = night, after_dark = dark, dark_ends = ends }
end

return A
