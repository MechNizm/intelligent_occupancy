--[[
  Sunrise and sunset from the home's latitude and longitude (the sunrise equation, as NOAA's simple form: good to a
  minute or two). Used for rooms lit only after dark (outside rooms). Times are Unix seconds (UTC), so the
  controller's time zone doesn't matter.
]]
local SUN = {}
local rad, deg = math.rad, math.deg
local sin, cos, asin, acos = math.sin, math.cos, math.asin, math.acos

--- (rise, set) for the solar day nearest t, or "day" / "night" when the sun doesn't rise or set that day
function SUN.times(t, lat, lon)
  local jd = t / 86400 + 2440587.5
  local n = math.floor(jd - 2451545.0 + 0.0008 + 0.5)
  local js = n - lon / 360
  local m = (357.5291 + 0.98560028 * js) % 360
  local c = 1.9148 * sin(rad(m)) + 0.02 * sin(rad(2 * m)) + 0.0003 * sin(rad(3 * m))
  local l = (m + c + 180 + 102.9372) % 360
  local jt = 2451545.0 + js + 0.0053 * sin(rad(m)) - 0.0069 * sin(rad(2 * l))
  local d = asin(sin(rad(l)) * sin(rad(23.44)))
  local cw = (sin(rad(-0.833)) - sin(rad(lat)) * sin(d)) / (cos(rad(lat)) * cos(d))
  if cw > 1 then return "night" end
  if cw < -1 then return "day" end
  local w = deg(acos(cw))
  local function unix(j) return math.floor((j - 2440587.5) * 86400 + 0.5) end
  return unix(jt - w / 360), unix(jt + w / 360)
end

--- is t between sunset and sunrise?
function SUN.dark(t, lat, lon)
  for _, off in ipairs({ -86400, 0, 86400 }) do
    local r, s = SUN.times(t + off, lat, lon)
    if r == "day" and off == 0 then return false end
    if type(r) == "number" and t >= r and t < s then return false end
  end
  return true
end

return SUN
