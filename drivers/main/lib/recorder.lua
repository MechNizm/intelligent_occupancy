--[[
  Who changed a light. Each change is held for SCENE_S seconds, then tagged:
    driver  - this driver sent that light a command in the last DRIVER_S seconds (from phase 4)
    scene   - another light changed within SCENE_S seconds of it (a scene, a keypad button doing several lights,
              or other programming), or an Advanced Lighting scene ran just then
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
function R.ready(rec, t, all)
  local out, keep = {}, {}
  for _, c in ipairs(rec.pending) do
    if all or t - c.t >= R.SCENE_S then
      local who = "person"
      local s = rec.sent[c.l]
      if s and c.t - s <= R.DRIVER_S and c.t >= s then who = "driver"
      else
        if c.scene then who = "scene" end
        if rec.last_scene and math.abs(c.t - rec.last_scene) <= R.SCENE_S + 1 then who = "scene" end
        for _, o in ipairs(rec.pending) do if o ~= c and o.l ~= c.l and math.abs(o.t - c.t) <= R.SCENE_S then who = "scene" end end
        if who == "person" and c.quiet then who = "quiet" end
      end
      out[#out + 1] = { t = c.t, l = c.l, v = c.v, p = c.p, w = who }
    else keep[#keep + 1] = c end
  end
  -- a change tagged now still decides for the changes still waiting (a scene is all its lights)
  for _, c in ipairs(keep) do for _, o in ipairs(out) do if o.l ~= c.l and math.abs(o.t - c.t) <= R.SCENE_S then c.scene = true end end end
  rec.pending = keep
  return out
end

return R
