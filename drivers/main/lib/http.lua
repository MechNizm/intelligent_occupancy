--[[ Minimal HTTP/1.1 request parser and response builder for the driver's web pages and JSON API.
     One request per connection (responses carry "Connection: close"). ]]
local H = {}

H.MAX_BODY = 4 * 1024 * 1024

H.TYPES = {
  html = "text/html; charset=utf-8", js = "application/javascript; charset=utf-8", css = "text/css; charset=utf-8",
  json = "application/json; charset=utf-8", png = "image/png", svg = "image/svg+xml", ico = "image/x-icon",
  csv = "text/csv; charset=utf-8", txt = "text/plain; charset=utf-8", woff2 = "font/woff2",
}
H.STATUS = { [200] = "OK", [204] = "No Content", [302] = "Found", [304] = "Not Modified", [400] = "Bad Request", [401] = "Unauthorized",
  [403] = "Forbidden", [404] = "Not Found", [405] = "Method Not Allowed", [409] = "Conflict", [413] = "Payload Too Large",
  [429] = "Too Many Requests", [500] = "Internal Server Error", [503] = "Service Unavailable" }

function H.urldecode(s)
  s = s:gsub("+", " ")
  return (s:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end

function H.parse_query(q)
  local t = {}
  for pair in (q or ""):gmatch("[^&]+") do
    local k, v = pair:match("^([^=]*)=?(.*)$")
    if k and k ~= "" then t[H.urldecode(k)] = H.urldecode(v or "") end
  end
  return t
end

--- Try to parse one request from buf. Returns req, rest | nil (need more data) | false, err
function H.parse(buf)
  local head_end = buf:find("\r\n\r\n", 1, true)
  if not head_end then
    if #buf > 16384 then return false, "headers too large" end
    return nil
  end
  local head = buf:sub(1, head_end - 1)
  local first, rest_head = head:match("^([^\r\n]*)\r?\n?(.*)$")
  local method, target = first:match("^(%u+)%s+(%S+)%s+HTTP/%d%.%d$")
  if not method then return false, "bad request line" end
  local headers = {}
  for line in rest_head:gmatch("[^\r\n]+") do
    local k, v = line:match("^([^:]+):%s*(.-)%s*$")
    if k then headers[k:lower()] = v end
  end
  local len = tonumber(headers["content-length"] or "0") or 0
  if len > H.MAX_BODY then return false, "body too large" end
  local body_start = head_end + 4
  if #buf < body_start + len - 1 then return nil end
  local path, query = target:match("^([^?]*)%??(.*)$")
  local req = {
    method = method, path = H.urldecode(path), query = H.parse_query(query), headers = headers,
    body = buf:sub(body_start, body_start + len - 1),
  }
  return req, buf:sub(body_start + len)
end

function H.response(status, body, ctype, extra)
  body = body or ""
  local lines = {
    string.format("HTTP/1.1 %d %s", status, H.STATUS[status] or "Status"),
    "Content-Type: " .. (ctype or H.TYPES.txt),
    "Content-Length: " .. #body,
    "Cache-Control: " .. ((extra and extra["Cache-Control"]) or "no-store"),
    "X-Content-Type-Options: nosniff",
    "Connection: close",
  }
  for k, v in pairs(extra or {}) do if k ~= "Cache-Control" then lines[#lines + 1] = k .. ": " .. v end end
  return table.concat(lines, "\r\n") .. "\r\n\r\n" .. body
end

function H.type_for(path)
  local ext = path:match("%.([%w]+)$")
  return H.TYPES[ext or ""] or "application/octet-stream"
end

--- Constant-time-ish string compare for tokens/PINs
function H.same(a, b)
  if type(a) ~= "string" or type(b) ~= "string" or #a ~= #b then return false end
  local diff = 0
  for i = 1, #a do if a:byte(i) ~= b:byte(i) then diff = diff + 1 end end
  return diff == 0
end

--- Is ip in a comma-separated allow list? Empty list = allow all.
function H.ip_allowed(ip, list)
  if not list or list:match("^%s*$") then return true end
  ip = (ip or ""):gsub("^::ffff:", "")
  for item in list:gmatch("[^,%s]+") do
    if item == ip then return true end
    local prefix = item:match("^(.-)%*$")       -- "192.168.1.*"
    if prefix and ip:sub(1, #prefix) == prefix then return true end
  end
  return false
end

return H
