--[[
  Who changed a light. Each change is held for SCENE_S seconds, then tagged:
    driver  - this driver sent that light a command in the last DRIVER_S seconds (from phase 4)
    scene   - an Advanced Lighting scene ran just then, or other lights in other rooms changed within SCENE_S
              seconds of it (programming, a whole-house button)
    person, with g = 1: other lights changed with it, all in the same room (a touchscreen or keypad doing the
              room's lights together, or a light group): someone chose that room's lights
    programmed - a light marked as switched by the home's own programming (a porch light on camera motion)
    quiet   - no motion anywhere in the home for QUIET_S seconds (a timer, the app from away)
    person  - anything else: someone at a switch, a keypad or the app at home
  Only person changes count as evidence of what people want.
]]
local R = {}
R.SCENE_S, R.DRIVER_S, R.QUIET_S = 1.5, 5, 180

function R.new() return { pending = {}, sent = {}, last_motion = nil, last_scene = nil } end

function R.motion(rec, t) rec.last_motion = t end
function R.sent(rec, light, t) rec.sent[light] = t end
--- an Advanced Lighting scene ran: the light changes it makes are the scene's, not a person's
function R.scene(rec, t) rec.last_scene = t end
--- who ran a scene: the same rules as a light (quiet when nobody's about)
function R.scene_who(rec, t) return (not rec.last_motion or t - rec.last_motion > R.QUIET_S) and "quiet" or "person" end

function R.light(rec, t, light, level, prev)
  rec.pending[#rec.pending + 1] = { t = t, l = light, v = level, p = prev, quiet = not rec.last_motion or t - rec.last_motion > R.QUIET_S }
end

--- the changes old enough to tag, in time order
-- true when lights a and b share a room on the plan
local function same_room(rooms_of, a, b)
  if not rooms_of then return false end
  for _, x in ipairs(rooms_of(a) or {}) do for _, y in ipairs(rooms_of(b) or {}) do if x == y then return true end end end
  return false
end

--- rooms_of(light) -> { room ids } from the floorplan (optional: without it, lights together are a scene)
--- programmed(light) -> true for a light marked as switched by programming (optional)
function R.ready(rec, t, all, rooms_of, programmed)
  local out, keep = {}, {}
  rec.done = rec.done or {}
  -- the changes tagged a moment ago still count as "changed with it" for the ones waiting
  local done = {}
  for _, o in ipairs(rec.done) do if t - o.t <= 2 * R.SCENE_S + 2 then done[#done + 1] = o end end
  rec.done = done
  for _, c in ipairs(rec.pending) do
    if all or t - c.t >= R.SCENE_S then
      local who, g = "person", nil
      local s = rec.sent[c.l]
      if s and c.t - s <= R.DRIVER_S and c.t >= s then who = "driver"
      elseif programmed and programmed(c.l) then who = "programmed"
      else
        local with, apart = false, false
        local function check(o)
          if o ~= c and o.l ~= c.l and math.abs(o.t - c.t) <= R.SCENE_S and not (programmed and programmed(o.l)) then
            with = true
            if not same_room(rooms_of, c.l, o.l) then apart = true end
          end
        end
        for _, o in ipairs(rec.pending) do check(o) end
        for _, o in ipairs(done) do check(o) end
        if rec.last_scene and math.abs(c.t - rec.last_scene) <= R.SCENE_S + 1 then who = "scene"
        elseif apart then who = "scene"
        elseif with then g = 1 end
        if who == "person" and c.quiet then who = "quiet" end
      end
      out[#out + 1] = { t = c.t, l = c.l, v = c.v, p = c.p, w = who, g = g }
    else keep[#keep + 1] = c end
  end
  for _, o in ipairs(out) do rec.done[#rec.done + 1] = { t = o.t, l = o.l } end
  rec.pending = keep
  return out
end

return R
