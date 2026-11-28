--[[
  Thin wrappers around the Control4 DriverWorks API. Every platform call the driver makes goes
  through here, so (a) the rest of the code can be unit-tested with a mock C4 object and
  (b) anything that differs between OS versions is fixed in one place.

  SDK CHECK: calls marked "SDK CHECK" are written from the DriverWorks documentation as we
  understand it and must be confirmed on the target OS (spec 12, open questions).
]]
local IO = {}

local function has(fn) return C4 and type(C4[fn]) == "function" end
IO.has = has

--- logging -------------------------------------------------------------------
IO.level = 1 -- 0 off, 1 error, 2 warning, 3 info, 4 debug, 5 trace
IO.mode = "Print"
IO.prefix = "Occupancy"   -- at the start of every log line
local LEVELS = { "ERROR", "WARN", "INFO", "DEBUG", "TRACE" }
function IO.log(lvl, fmt, ...)
  if lvl > IO.level then return end
  local ok, msg = pcall(string.format, fmt, ...)
  if not ok then msg = tostring(fmt) end
  local line = string.format("[%s %s] %s", IO.prefix, LEVELS[lvl] or "?", msg)
  if IO.mode ~= "Log" then print(line) end
  if (IO.mode == "Log" or IO.mode == "Print and Log") and has("ErrorLog") then C4:ErrorLog(line) end
end

--- time & timers ---------------------------------------------------------------
IO.now = function() return os.time() end

-- C4:SetTimer(ms, fn(timer), repeat) returns a timer object with :Cancel()   (OS 2.10+)
function IO.timer(ms, fn, rep)
  if has("SetTimer") then
    return C4:SetTimer(ms, function(timer) local ok, err = pcall(fn, timer) if not ok then IO.log(1, "timer: %s", tostring(err)) end end, rep and true or false)
  end
  return nil
end
function IO.cancel(t) if t and t.Cancel then pcall(function() t:Cancel() end) end end

--- properties ----------------------------------------------------------------
function IO.prop(name) return Properties and Properties[name] end
function IO.update_prop(name, value)
  if has("UpdateProperty") then C4:UpdateProperty(name, tostring(value)) end
  if Properties then Properties[name] = tostring(value) end
end
function IO.show_prop(name, show) if has("SetPropertyAttribs") then C4:SetPropertyAttribs(name, show and 0 or 1) end end

--- variables -----------------------------------------------------------------
IO.vars = {}
function IO.add_var(name, value, vtype, hidden)
  if IO.vars[name] then return end
  if has("AddVariable") then C4:AddVariable(name, tostring(value == nil and "" or value), vtype, true, hidden and true or false) end
  IO.vars[name] = { type = vtype }
end
function IO.fmt(value)
  if type(value) == "boolean" then return value and "1" or "0" end
  if type(value) == "number" then
    if value == math.floor(value) and math.abs(value) < 1e15 then return string.format("%d", value) end
    return (string.format("%.6f", value):gsub("0+$", ""):gsub("%.$", ""))
  end
  return value
end

function IO.set_var(name, value)
  if not IO.vars[name] then return end
  value = IO.fmt(value)
  if has("SetVariable") then C4:SetVariable(name, tostring(value == nil and "" or value)) end
end
-- Variables added by the driver stay in the project across restarts, so a variable from before the last
-- restart (not in IO.vars) must be deleted too: always ask Control4 (a name it doesn't have is harmless).
function IO.del_var(name)
  if not name or name == "" then return end
  if has("DeleteVariable") then pcall(function() C4:DeleteVariable(name) end) end
  IO.vars[name] = nil
end
--- the names of this driver's own variables (DriverWorks keeps them in the Variables table), or nil
function IO.own_vars()
  if type(Variables) ~= "table" then return nil end
  local out = {}
  for name in pairs(Variables) do if type(name) == "string" then out[#out + 1] = name end end
  return out
end

--- events --------------------------------------------------------------------
function IO.fire(name) if has("FireEvent") then C4:FireEvent(name) end end
-- Dynamic events for scenarios. SDK CHECK: C4:AddEvent(id, name, description) / C4:DeleteEvent(id)
function IO.add_event(id, name, desc) if has("AddEvent") then pcall(function() C4:AddEvent(id, name, desc or name) end) return true end return false end
function IO.del_event(id) if has("DeleteEvent") then pcall(function() C4:DeleteEvent(id) end) end end

--- persistence ---------------------------------------------------------------
function IO.persist_get(key)
  if has("PersistGetValue") then return C4:PersistGetValue(key) end
  PersistData = PersistData or {}
  return PersistData[key]
end
function IO.persist_set(key, value)
  if has("PersistSetValue") then C4:PersistSetValue(key, value) return end
  PersistData = PersistData or {}
  PersistData[key] = value
end

--- files (history) -------------------------------------------------------------
-- SDK CHECK: C4:FileOpen / FileSetPos / FileGetSize / FileWrite / FileRead / FileClose /
-- FileExists / FileDelete operate in the driver's private storage folder.
-- We keep our own index of file names so we don't depend on a directory listing call.
IO.fs = {}
local function index() return IO.persist_get("history_files") or {} end
local function set_index(t) IO.persist_set("history_files", t) end
function IO.fs.list() local l = {} for name in pairs(index()) do l[#l + 1] = name end return l end
function IO.fs.append(name, text)
  if not has("FileOpen") then return false end
  local h = C4:FileOpen(name)
  if h == nil or h == -1 then IO.log(1, "Can't open %s", name) return false end
  local size = C4:FileGetSize(h) or 0
  C4:FileSetPos(h, size)
  C4:FileWrite(h, #text, text)
  C4:FileClose(h)
  local idx = index(); idx[name] = (idx[name] or 0) + #text; set_index(idx)
  return true
end
function IO.fs.read(name)
  if not has("FileOpen") or not C4:FileExists(name) then return nil end
  local h = C4:FileOpen(name)
  if h == nil or h == -1 then return nil end
  local size = C4:FileGetSize(h) or 0
  C4:FileSetPos(h, 0)
  local data = size > 0 and C4:FileRead(h, size) or ""
  C4:FileClose(h)
  return data
end
function IO.fs.delete(name)
  if has("FileDelete") then pcall(function() C4:FileDelete(name) end) end
  local idx = index(); idx[name] = nil; set_index(idx)
end
function IO.fs.size(name) return index()[name] or 0 end

--- a single small file in the driver's storage (the settings copy), outside the history index ---
function IO.file_write(name, text)
  if not has("FileOpen") then return false end
  if has("FileDelete") and C4:FileExists(name) then pcall(function() C4:FileDelete(name) end) end
  local ok = pcall(function()
    local h = C4:FileOpen(name)
    if h == nil or h == -1 then error("can't open") end
    -- the controller logs "Error deleting path" for every delete. Should the old file really still be there, the
    -- rest of a longer old copy is overwritten with spaces, so no stale text is left after the new one
    local old = C4:FileGetSize(h) or 0
    local data = old > #text and (text .. string.rep(" ", old - #text)) or text
    C4:FileSetPos(h, 0)
    C4:FileWrite(h, #data, data)
    C4:FileClose(h)
  end)
  if not ok then IO.log(1, "Can't write %s", name) end
  return ok
end
function IO.file_read(name)
  if not has("FileOpen") or not has("FileExists") or not C4:FileExists(name) then return nil end
  local ok, data = pcall(function()
    local h = C4:FileOpen(name)
    if h == nil or h == -1 then return nil end
    local size = C4:FileGetSize(h) or 0
    C4:FileSetPos(h, 0)
    local d = size > 0 and C4:FileRead(h, size) or ""
    C4:FileClose(h)
    return d
  end)
  return ok and data or nil
end

--- network: client to inverter ----------------------------------------------------
IO.NET_BINDING = 6001
-- SDK CHECK: binding 6001 is declared in driver.xml as a TCP consumer connection.
function IO.net_open(ip, port)
  if not has("CreateNetworkConnection") then return false end
  C4:CreateNetworkConnection(IO.NET_BINDING, ip)
  if has("NetPortOptions") then
    C4:NetPortOptions(IO.NET_BINDING, port, "TCP", { AUTO_CONNECT = false, MONITOR_CONNECTION = true, KEEP_CONNECTION = false, KEEP_ALIVE = true, DELIMITER = "" })
  end
  C4:NetConnect(IO.NET_BINDING, port)
  return true
end
function IO.net_close(port) if has("NetDisconnect") then C4:NetDisconnect(IO.NET_BINDING, port) end end
function IO.net_send(port, data) if has("SendToNetwork") then C4:SendToNetwork(IO.NET_BINDING, port, data) end end

--- network: searching the controller's subnet for the inverter (binding 6002) ---------
-- A second TCP consumer connection, used only to try addresses one at a time, so a search doesn't disturb the
-- connection to the inverter on 6001. SDK CHECK: binding 6002 is declared in driver.xml like 6001, and
-- C4:CreateNetworkConnection can point it at a new address before each NetConnect.
IO.SCAN_BINDING = 6002
function IO.scan_open(ip, port)
  if not has("CreateNetworkConnection") then return false end
  C4:CreateNetworkConnection(IO.SCAN_BINDING, ip)
  if has("NetPortOptions") then
    C4:NetPortOptions(IO.SCAN_BINDING, port, "TCP", { AUTO_CONNECT = false, MONITOR_CONNECTION = true, KEEP_CONNECTION = false, KEEP_ALIVE = false, DELIMITER = "" })
  end
  C4:NetConnect(IO.SCAN_BINDING, port)
  return true
end
function IO.scan_close(port) if has("NetDisconnect") then C4:NetDisconnect(IO.SCAN_BINDING, port) end end
function IO.scan_send(port, data) if has("SendToNetwork") then C4:SendToNetwork(IO.SCAN_BINDING, port, data) end end

--- serial: client to inverter (Modbus RTU) ---------------------------------------
-- Binding 1 is declared in driver.xml as an RS_232 consumer connection: in Composer, connect it to a controller
-- serial port, wired to an RS-232 to RS485 converter on the inverter's RS485 (Modbus) terminals.
-- SDK CHECK: C4:SendToSerial(binding, data) and the ReceivedFromSerial(idBinding, strData) callback; the port's
-- baud rate etc. come from <serialsettings> in driver.xml.
IO.SERIAL_BINDING = 1
function IO.serial_send(data)
  if not has("SendToSerial") then return false end
  C4:SendToSerial(IO.SERIAL_BINDING, data)
  return true
end

--- network: servers (setup page, history/dashboard pages, Modbus gateway) -------------
-- SDK CHECK: C4:CreateServer(port, delimiter, ssl); callbacks OnServerConnectionStatusChanged(handle, port, status),
-- OnServerDataIn(handle, data, clientAddress, clientPort); C4:ServerSend(handle, data); C4:ServerCloseClient(handle);
-- C4:DestroyServer(port).
function IO.server_start(port)
  if not has("CreateServer") then return false end
  local ok, err = pcall(function() C4:CreateServer(port, "", false) end)
  if not ok then IO.log(1, "Can't open port %d: %s", port, tostring(err)) end
  return ok
end
function IO.server_stop(port) if has("DestroyServer") then pcall(function() C4:DestroyServer(port) end) end end
function IO.server_send(handle, data) if has("ServerSend") then C4:ServerSend(handle, data) end end
function IO.server_close(handle) if has("ServerCloseClient") then pcall(function() C4:ServerCloseClient(handle) end) end end

--- devices -------------------------------------------------------------------------
function IO.device_id() return has("GetDeviceID") and C4:GetDeviceID() or 0 end
function IO.send_to_device(id, cmd, params) if has("SendToDevice") then C4:SendToDevice(tonumber(id), cmd, params or {}) end end

-- SDK CHECK: one of these returns the controller's LAN address on current OS versions.
function IO.controller_ip()
  for _, fn in ipairs({ "GetControllerNetworkAddress", "GetMyNetworkAddress" }) do
    if has(fn) then
      local ok, ip = pcall(function() return C4[fn](C4) end)
      if ok and type(ip) == "string" and ip ~= "" then return ip end
    end
  end
  return nil
end

--- web view (uibutton proxy, binding 5001) -------------------------------------------
-- Tells the uibutton proxy the address its web view should open, replacing driver.xml's static
-- <web_view_url>. Same call as Control4's WebView driver (webview.c4z): URL_CHANGED { url = ... },
-- sent now and again 3 s later, because the proxy may not be ready yet just after start-up.
IO.WEB_VIEW_BINDING = 5001
function IO.set_web_view_url(url)
  if not has("SendToProxy") or not url or url == "" then return end
  local function send() pcall(function() C4:SendToProxy(IO.WEB_VIEW_BINDING, "URL_CHANGED", { url = url }) end) end
  send()
  if has("SetTimer") then pcall(function() C4:SetTimer(3000, function() send() end, false) end) end
end

--- keypad Button Link connections (as in Control4's Security Light driver) ----------------------------
-- C4:SendToProxy(binding, "BUTTON_COLORS", { ON_COLOR = { COLOR_STR = "rrggbb" }, OFF_COLOR = ... }, "NOTIFY"),
-- C4:SendToProxy(binding, "MATCH_LED_STATE", { STATE = "1" / "0" }); the keypad sends DO_CLICK (and
-- REQUEST_BUTTON_COLORS) to ReceivedFromProxy on that binding.
function IO.send_to_proxy(binding, cmd, params, notify)
  if not has("SendToProxy") then return end
  pcall(function()
    if notify then C4:SendToProxy(tonumber(binding), cmd, params or {}, notify) else C4:SendToProxy(tonumber(binding), cmd, params or {}) end
  end)
end
-- SDK CHECK: C4:AddDynamicBinding(id, "CONTROL", provider, name, class, hidden, autobind) adds a connection in
-- Composer; Director keeps what it is bound to while the driver adds it again with the same id at each start.
-- C4:RenameBinding(id, name) where the OS has it; C4:RemoveDynamicBinding(id) removes it (and its connection).
function IO.add_binding(id, name, class)
  if not has("AddDynamicBinding") then return false end
  return (pcall(function() C4:AddDynamicBinding(tonumber(id), "CONTROL", true, name, class or "BUTTON_LINK", false, false) end))
end
function IO.rename_binding(id, name)
  if not has("RenameBinding") then return false end
  return (pcall(function() C4:RenameBinding(tonumber(id), name) end))
end
function IO.remove_binding(id)
  if has("RemoveDynamicBinding") then pcall(function() C4:RemoveDynamicBinding(tonumber(id)) end) end
end
--- a property's list of choices (a LIST property filled by the driver)
function IO.prop_list(name, items, value)
  if has("UpdatePropertyList") then pcall(function() C4:UpdatePropertyList(name, items, value) end) end
end

--- Navigator web view bridge: replies to pages opened in a Navigator web view (touchscreens, the app at home and
--- away). The page subscribes with C4.subscribeToDataToUi(true) and receives this in window.onDataToUi.
-- Confirmed on a controller in the Energy Dashboard driver 0.1.139: C4:SendDataToUI(strCommand, tParams) reaches
-- the web views of this driver's own button.
function IO.send_data_to_ui(cmd, params)
  if not has("SendDataToUI") then return false end
  return (pcall(function() C4:SendDataToUI(cmd, params or {}) end))
end

--- other devices in the project (lights, motion sensors) -----------------------------
-- SDK CHECK: C4:GetDevices(filter) (OS 3) returns { [deviceId] = { deviceName = , roomName = , roomId = , ... } }.
-- Older OS versions only have C4:GetDevicesByC4iName(c4i) -> { [deviceId] = name }. Both are tried.
function IO.get_devices(c4i)
  if has("GetDevices") then
    local ok, t = pcall(function() return C4:GetDevices({ C4iNames = c4i }) end)
    if ok and type(t) == "table" and next(t) then return t, "GetDevices" end
  end
  if has("GetDevicesByC4iName") then
    local ok, t = pcall(function() return C4:GetDevicesByC4iName(c4i) end)
    if ok and type(t) == "table" then return t, "GetDevicesByC4iName" end
  end
  return nil
end
function IO.device_name(id)
  if has("GetDeviceDisplayName") then
    local ok, n = pcall(function() return C4:GetDeviceDisplayName(tonumber(id)) end)
    if ok and type(n) == "string" and n ~= "" then return n end
  end
  return nil
end
-- SDK CHECK: C4:GetDeviceVariables(id) -> { [varId] = { name = , value = , ... } }
function IO.device_vars(id)
  if not has("GetDeviceVariables") then return nil end
  local ok, t = pcall(function() return C4:GetDeviceVariables(tonumber(id)) end)
  return ok and type(t) == "table" and t or nil
end
function IO.get_device_var(id, vid)
  if not has("GetDeviceVariable") then return nil end
  local ok, v = pcall(function() return C4:GetDeviceVariable(tonumber(id), tonumber(vid)) end)
  if ok and v ~= nil then return tostring(v) end
  return nil
end
-- C4:RegisterVariableListener(idDevice, idVariable): changes arrive in OnWatchedVariableChanged(idDevice, idVariable, strValue)
function IO.listen(id, vid)
  if not has("RegisterVariableListener") then return false end
  return (pcall(function() C4:RegisterVariableListener(tonumber(id), tonumber(vid)) end))
end
function IO.unlisten(id, vid)
  if has("UnregisterVariableListener") then pcall(function() C4:UnregisterVariableListener(tonumber(id), tonumber(vid)) end) end
end

--- Advanced Lighting scenes (the agent) ------------------------------------------------------------
-- C4:GetDevices({}) lists every device with its driverFileName (DriverWorks API, GetDevices)
-- SDK CHECK (confirmed in the Energy Dashboard driver): C4:GetBoundProviderDevice(idDevice, idBinding)
function IO.bindings_supported() return has("GetBoundProviderDevice") end
function IO.bound_provider(id, binding)
  if not has("GetBoundProviderDevice") then return nil end
  local ok, v = pcall(function() return C4:GetBoundProviderDevice(tonumber(id), tonumber(binding)) end)
  if not ok then return nil, "failed" end
  v = tonumber(v)
  return v and v > 0 and v or nil
end
function IO.all_devices()
  if not has("GetDevices") then return nil end
  local ok, t = pcall(function() return C4:GetDevices({}) end)
  return ok and type(t) == "table" and t or nil
end
-- another driver's events arrive in OnDeviceEvent(firingDeviceId, eventId) (RegisterDeviceEvent, 2.9.0)
function IO.listen_event(dev, ev)
  if not has("RegisterDeviceEvent") then return false end
  return (pcall(function() C4:RegisterDeviceEvent(tonumber(dev), tonumber(ev)) end))
end
function IO.unlisten_event(dev, ev)
  if has("UnregisterDeviceEvent") then pcall(function() C4:UnregisterDeviceEvent(tonumber(dev), tonumber(ev)) end) end
end
-- a request another driver answers synchronously, in XML (SendUIRequest, 2.9.0)
function IO.ui_request(dev, cmd, params)
  if not has("SendUIRequest") then return nil end
  local ok, r = pcall(function() return C4:SendUIRequest(tonumber(dev), cmd, params or {}) end)
  return ok and r ~= nil and tostring(r) or nil
end

--- random token --------------------------------------------------------------------
function IO.token(n)
  local chars = "abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789"
  math.randomseed(os.time() + math.floor((os.clock() * 1e6) % 1e6))
  local t = {}
  for i = 1, n or 24 do local k = math.random(1, #chars); t[i] = chars:sub(k, k) end
  return table.concat(t)
end


--- the project's location (Composer: the project's address, latitude and longitude) ----------
-- SDK CHECK: not in the DriverWorks docs we have. Other drivers read the project's latitude and
-- longitude as general variables 1001 and 1002 of device 1 (the project); C4:GetProjectProperty is
-- tried as well. Returns lat, lon, how (1-3) or nil when none of them gives two numbers.
function IO.project_location()
  local tries = {}
  if has("GetDeviceVariable") then tries[#tries + 1] = function() return C4:GetDeviceVariable(1, 1001), C4:GetDeviceVariable(1, 1002) end end
  if has("GetVariable") then tries[#tries + 1] = function() return C4:GetVariable(1, 1001), C4:GetVariable(1, 1002) end end
  if has("GetProjectProperty") then tries[#tries + 1] = function() return C4:GetProjectProperty("latitude"), C4:GetProjectProperty("longitude") end end
  for i, f in ipairs(tries) do
    local ok, a, b = pcall(f)
    if ok and tonumber(a) and tonumber(b) then return tonumber(a), tonumber(b), i end
  end
  return nil
end

--- web requests (the Open-Meteo weather forecast) -------------------------------------
-- As the MechNizm energy_monitoring driver: OS 3 C4:url() transfers first
-- (t:OnDone(fn(transfer, responses, errCode, errMsg)):Get(url, headers), responses[#responses] =
-- { code, headers, body }), then C4:urlGet(url, headers, false, fn(ticket, data, code, headers, err)).
-- cb(ok, code, body_or_error). opts: C4:url() options, e.g. { connect_timeout = 20, timeout = 60 }
function IO.http_get(url, cb, headers, opts)
  headers = headers or {}
  if has("url") then
    local ok, err = pcall(function()
      local t = C4:url()
      if opts and t.SetOption then
        for k, v in pairs(opts) do
          local set, e = pcall(function() t:SetOption(k, v) end)
          if not set then IO.log(2, "C4:url option %s: %s", tostring(k), tostring(e)) end
        end
      end
      t:OnDone(function(_, responses, errCode, errMsg)
        local r = type(responses) == "table" and responses[#responses] or nil
        if (errCode and errCode ~= 0) or not r then cb(false, r and r.code or 0, errMsg or "request failed")
        else cb(true, tonumber(r.code) or 0, r.body or "") end
      end)
      t:Get(url, headers)
    end)
    if ok then return true end
    IO.log(2, "C4:url failed: %s", tostring(err))
  end
  if has("urlGet") then
    local ok = pcall(function()
      C4:urlGet(url, headers, false, function(_, data, code, _, errStr)
        if errStr and errStr ~= "" then cb(false, tonumber(code) or 0, errStr) else cb(true, tonumber(code) or 0, data or "") end
      end)
    end)
    if ok then return true end
  end
  cb(false, 0, "No web request API on this controller")
  return false
end

return IO
