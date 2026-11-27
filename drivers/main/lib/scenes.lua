--[[
  Advanced Lighting scenes, run by Control4's Advanced Lighting agent (docs-driverworks-proxyprotocol, "Advanced
  Lighting Scene Agent"):
    commands to the agent:  ACTIVATE_SCENE / DEACTIVATE_SCENE / TOGGLE_SCENE { SCENE_ID = n }
    events from the agent:  Scene Activated (id = scene * 5), Scene Deactivated (scene * 5 + 1),
                            Scene Invoked (scene * 5 + 4: run, even if it was active already)
  A driver hears the events with C4:RegisterDeviceEvent(agent, event id) -> OnDeviceEvent(agent, event id).
  The agent has no variables, and reading its list of scenes isn't documented: the driver tries a few likely
  requests (SDK CHECK), and otherwise learns scenes by listening while someone runs each one.

  A scene on the floorplan: { agent = <agent device id>, id = <scene id>, name, room, shared = [rooms] }
  Its key, used like a light's id in the log and the model: "s<agent>_<id>".
]]
local S = {}

S.LISTEN_IDS = 200        -- while listening for scenes: scene ids 0..199
S.LISTEN_S = 600          -- for 10 minutes
S.REQUESTS = { "GET_SCENES", "GET_SCENE_LIST", "GET_ALL_SCENES" }   -- SDK CHECK: not documented

function S.key(agent, id) return "s" .. math.floor(tonumber(agent) or 0) .. "_" .. math.floor(tonumber(id) or 0) end
function S.parse_key(k)
  local a, i = tostring(k or ""):match("^s(%d+)_(%d+)$")
  if not a then return nil end
  return tonumber(a), tonumber(i)
end
function S.is_key(k) return type(k) == "string" and k:match("^s%d+_%d+$") ~= nil end

--- the agent's event ids for a scene
function S.events(id) return { activated = id * 5, deactivated = id * 5 + 1, invoked = id * 5 + 4 } end
--- what an agent event means: scene id, and "activated" | "deactivated" | "invoked" | nil (the others)
function S.event_of(ev)
  ev = tonumber(ev)
  if not ev or ev < 0 then return nil end
  local id, k = math.floor(ev / 5), ev % 5
  local kind = (k == 0 and "activated") or (k == 1 and "deactivated") or (k == 4 and "invoked") or nil
  return id, kind
end

--- the Advanced Lighting agents in the project: [{ id, name }]
function S.find_agents(devices)
  local out = {}
  for id, d in pairs(devices or {}) do
    if type(d) == "table" then
      local f, n = tostring(d.driverFileName or ""):lower(), tostring(d.deviceName or ""):lower()
      if (f:find("advanced_lighting", 1, true) or f:find("advancedlighting", 1, true) or n:find("advanced lighting", 1, true)) then
        out[#out + 1] = { id = tonumber(id), name = d.deviceName or "Advanced Lighting" }
      end
    end
  end
  table.sort(out, function(a, b) return a.id < b.id end)
  return out
end

local function unxml(s)
  return (tostring(s):gsub("&lt;", "<"):gsub("&gt;", ">"):gsub("&quot;", '"'):gsub("&apos;", "'"):gsub("&amp;", "&"))
end
--- scenes in an XML (or JSON-ish) reply: [{ id, name }]. Takes <scene id="3" name="Bright"/>, <scene><id>3</id>
--- <name>Bright</name></scene>, and "id":3,"name":"Bright" pairs.
function S.parse_list(text)
  local out, seen = {}, {}
  local function add(id, name)
    id = tonumber(id)
    if id and id >= 0 and not seen[id] then seen[id] = true; out[#out + 1] = { id = id, name = unxml(name or ("Scene " .. id)) } end
  end
  text = tostring(text or "")
  for tag in text:gmatch("<[Ss]cene%s[^>]*>") do
    add(tag:match('[Ii][Dd]%s*=%s*"(%d+)"'), tag:match('[Nn]ame%s*=%s*"([^"]*)"'))
  end
  for body in text:gmatch("<[Ss]cene>(.-)</[Ss]cene>") do
    add(body:match("<[Ii][Dd]>%s*(%d+)%s*</[Ii][Dd]>"), body:match("<[Nn]ame>(.-)</[Nn]ame>"))
  end
  for id, name in text:gmatch('"[Ii][Dd]"%s*:%s*(%d+)%s*,%s*"[Nn]ame"%s*:%s*"([^"]*)"') do add(id, name) end
  table.sort(out, function(a, b) return a.id < b.id end)
  return out
end

return S
