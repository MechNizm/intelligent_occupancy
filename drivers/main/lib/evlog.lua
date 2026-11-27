--[[
  The event log: one file a day (events-YYYY-MM-DD.jsonl in driver storage), one JSON object a line.
    { "t": time, "s": sensor id, "m": 1 | 0 }                      motion started / cleared
    { "t": time, "l": light id, "v": level, "p": previous, "w": who } a light changed; who = person | scene | quiet | driver
  Lines are held in memory and written once a minute (and before a restart or a mode change). Kept 30 days.
  The learned model can always be rebuilt from these files ("Relearn from history").
]]
local IO = require("lib.c4io")
local J = require("lib.json")

local L = {}
L.KEEP_DAYS = 30
L.RECENT = 60     -- recent events kept in memory for the Insights page

function L.new() return { buf = {}, recent = {}, today_n = 0, today = nil } end

function L.file_for(t) return "events-" .. os.date("%Y-%m-%d", t) .. ".jsonl" end

function L.add(lg, ev)
  local f = L.file_for(ev.t)
  local text = J.encode(ev)
  lg.buf[f] = lg.buf[f] or {}
  table.insert(lg.buf[f], text)
  table.insert(lg.recent, ev)
  if #lg.recent > L.RECENT then table.remove(lg.recent, 1) end
  if lg.today ~= f then lg.today, lg.today_n = f, 0 end
  lg.today_n = lg.today_n + 1
end

function L.flush(lg)
  local n = 0
  for f, lines in pairs(lg.buf) do
    if #lines > 0 then
      IO.fs.append(f, table.concat(lines, "\n") .. "\n")
      n = n + #lines
    end
  end
  lg.buf = {}
  return n
end

--- the log files, oldest first
function L.files()
  local out = {}
  for _, f in ipairs(IO.fs.list()) do if f:match("^events%-%d%d%d%d%-%d%d%-%d%d%.jsonl$") then out[#out + 1] = f end end
  table.sort(out)
  return out
end

--- the events in one file (unreadable lines are skipped)
function L.read(f)
  local out = {}
  for line in (IO.fs.read(f) or ""):gmatch("[^\n]+") do
    local ev = J.decode(line)
    if type(ev) == "table" and tonumber(ev.t) then out[#out + 1] = ev end
  end
  return out
end

--- after a restart: the latest events back from the files (for the Insights page), and today's count.
--- Only the last RECENT lines are decoded, so a long day's file stays cheap to open.
function L.resume(lg, now)
  local today = L.file_for(now)
  local files = L.files()
  local recent = {}
  for i = #files, 1, -1 do
    local text = IO.fs.read(files[i]) or ""
    local lines = {}
    for line in text:gmatch("[^\n]+") do lines[#lines + 1] = line end
    if files[i] == today then lg.today, lg.today_n = today, #lines end
    local got = {}
    for j = #lines, math.max(1, #lines - (L.RECENT - #recent) + 1), -1 do
      local ev = J.decode(lines[j])
      if type(ev) == "table" and tonumber(ev.t) then table.insert(got, 1, ev) end
    end
    for j = #got, 1, -1 do table.insert(recent, 1, got[j]) end
    if #recent >= L.RECENT or i <= #files - 2 then break end   -- today and yesterday at most
  end
  lg.recent = recent
end

--- delete files older than KEEP_DAYS
function L.prune(now)
  local cut = "events-" .. os.date("%Y-%m-%d", now - L.KEEP_DAYS * 86400) .. ".jsonl"
  local n = 0
  for _, f in ipairs(L.files()) do if f < cut then IO.fs.delete(f); n = n + 1 end end
  return n
end

function L.size()
  local n = 0
  for _, f in ipairs(L.files()) do n = n + IO.fs.size(f) end
  return n
end

return L
