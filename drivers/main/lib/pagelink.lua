--[[
  Link between the web pages (Composer tabs, touchscreen web views) and the driver.

  Composer opens www pages from the controller's web server with ?apihost=&driverid=&apitoken=.
  The page sends commands to this driver through the controller's REST API
  (POST /api/v1/items/<driverid>/commands) and reads replies from a hidden variable
  (GET /api/v1/items/<driverid>/variables?varnames=IO_API_REPLY).

    IO_API       { ID, METHOD, PATH, BODY, SIZE }  run the request, publish the first piece
    IO_API_PART  { ID, OFFSET, SIZE }              publish another piece of a stored reply

  The variable holds  "<id>|<offset>|<total>|<length>|<text>". The reply text is ASCII-only JSON
  (non-ASCII escaped as \uXXXX), so offsets and lengths are the same in Lua and JavaScript, and a
  page can tell when a long value was cut short (received length ~= <length>) and ask again with
  a smaller SIZE.
]]
local P = {}
P.VAR = "IO_API_REPLY"
P.KEEP_S = 120
P.MAX_REPLIES = 20
P.DEFAULT_SIZE = 6000
P.SLOTS = 8   -- separate reply variables IO_API_REPLY_1..8, so open pages don't overwrite each other

function P.var_for(slot)
  slot = tonumber(slot)
  if slot and slot >= 1 and slot <= P.SLOTS and slot == math.floor(slot) then return P.VAR .. "_" .. slot end
  return P.VAR
end

local floor = math.floor

-- UTF-8 -> \uXXXX (with surrogate pairs) so the text is pure ASCII
function P.ascii(s)
  return (s:gsub("[\192-\247][\128-\191]*", function(seq)
    local b = { seq:byte(1, -1) }
    local cp
    if b[1] >= 240 and #b >= 4 then cp = (b[1] - 240) * 262144 + (b[2] - 128) * 4096 + (b[3] - 128) * 64 + (b[4] - 128)
    elseif b[1] >= 224 and #b >= 3 then cp = (b[1] - 224) * 4096 + (b[2] - 128) * 64 + (b[3] - 128)
    elseif b[1] >= 192 and #b >= 2 then cp = (b[1] - 192) * 64 + (b[2] - 128)
    else return "?" end
    if cp >= 65536 then
      cp = cp - 65536
      return string.format("\\u%04x\\u%04x", 55296 + floor(cp / 1024), 56320 + cp % 1024)
    end
    return string.format("\\u%04x", cp)
  end))
end

function P.new()
  return { replies = {}, order = {} }
end

local function prune(st, now)
  local keep = {}
  for _, id in ipairs(st.order) do
    local r = st.replies[id]
    if r and now - r.t <= P.KEEP_S then keep[#keep + 1] = id else st.replies[id] = nil end
  end
  while #keep > P.MAX_REPLIES do st.replies[table.remove(keep, 1)] = nil end
  st.order = keep
end

--- Store a reply text (already JSON) under id. Returns the first piece.
function P.store(st, id, text, now, size)
  prune(st, now)
  id = tostring(id)
  if not st.replies[id] then st.order[#st.order + 1] = id end
  st.replies[id] = { text = P.ascii(text), t = now }
  return P.piece(st, id, 0, size)
end

--- The variable value for one piece of a stored reply, or nil if the reply has expired.
function P.piece(st, id, offset, size)
  local r = st.replies[tostring(id)]
  if not r then return nil end
  offset = floor(tonumber(offset) or 0)
  size = floor(tonumber(size) or P.DEFAULT_SIZE)
  if size < 200 then size = 200 end
  local part = r.text:sub(offset + 1, offset + size)
  return string.format("%s|%d|%d|%d|%s", tostring(id), offset, #r.text, #part, part)
end

--- base64, for the Navigator web view bridge (C4.sendCommand { DATA = base64 } in, SendDataToUI { PIECE = base64 } out).
--- Plain arithmetic, no bit library, so it runs on the controller's Lua 5.1 and in the tests.
local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local DEC = {}
for i = 1, 64 do DEC[B64:byte(i)] = i - 1 end
function P.b64enc(s)
  local out, n = {}, #s
  for i = 1, n, 3 do
    local a, b, c = s:byte(i, i + 2)
    local v = a * 65536 + (b or 0) * 256 + (c or 0)
    local c1, c2, c3, c4 = floor(v / 262144) % 64, floor(v / 4096) % 64, floor(v / 64) % 64, v % 64
    out[#out + 1] = B64:sub(c1 + 1, c1 + 1) .. B64:sub(c2 + 1, c2 + 1) .. (b and B64:sub(c3 + 1, c3 + 1) or "=") .. (c and B64:sub(c4 + 1, c4 + 1) or "=")
  end
  return table.concat(out)
end
function P.b64dec(s)
  s = tostring(s or ""):gsub("[^%w%+/]", "")
  local out = {}
  for i = 1, #s, 4 do
    local v, k = 0, 0
    for j = i, i + 3 do
      local d = DEC[s:byte(j) or -1]
      if d then v = v * 64 + d; k = k + 1 else v = v * 64 end
    end
    local a, b, c = floor(v / 65536) % 256, floor(v / 256) % 256, v % 256
    if k >= 2 then out[#out + 1] = string.char(a) end
    if k >= 3 then out[#out + 1] = string.char(b) end
    if k >= 4 then out[#out + 1] = string.char(c) end
  end
  return table.concat(out)
end

return P
