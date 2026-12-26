local strings = require("auto_group.strings")

local M = {}

local function log(level, message)
  if rex.log then
    rex.log(level, "auto_group: " .. message)
  end
end

function M.app_clients()
  local ok, list = pcall(rex.call, "client.list", { kinds = { "app" } })
  local clients = {}
  if not ok or not list then return clients end
  for _, client in ipairs(list.clients or {}) do
    if client.client_id and client.connection_state ~= "lost" then
      table.insert(clients, client.client_id)
    end
  end
  return clients
end

local function error_text(err)
  if type(err) == "table" then
    return tostring(err.message or err.code or err)
  end
  return tostring(err or "")
end

local function remote_control_refused(err)
  local text = error_text(err)
  return text:find("Remote Control", 1, true) ~= nil
    or text:find("not accepting actions", 1, true) ~= nil
end

local function perform_probe(app, action)
  local ok, _, err = pcall(rex.call, "client.perform", {
    client_id = app,
    action = action,
    args = {},
    timeout_ms = 3000,
  })
  if not ok then return nil, "probe failed" end
  return err == nil, err
end

-- Probe the app instead of reading a platform settings store. A refused
-- action means Remote Control is off; a missing app means unknown.
-- client.update.status reports state and does not change the sidebar.
-- session.expand is the fallback on older apps, and it can unfold a session.
function M.remote_control_enabled()
  local clients = M.app_clients()
  if #clients == 0 then return nil end
  local saw_refusal = false
  for _, app in ipairs(clients) do
    local enabled, err = perform_probe(app, "client.update.status")
    if enabled == nil then return nil end
    if not enabled and remote_control_refused(err) then
      saw_refusal = true
    elseif not enabled then
      local text = error_text(err)
      if text:find("not_supported", 1, true) or text:find("not supported", 1, true) then
        enabled, err = perform_probe(app, "session.expand")
        if enabled == nil then return nil end
        if not enabled and remote_control_refused(err) then
          saw_refusal = true
        end
      end
    end
  end
  if saw_refusal then return false end
  return true
end

local function notify(title, body)
  if not rex.exec then return end
  local host = rex.host and rex.host() or nil
  local platform = host and host.platform or nil
  if platform == "macos" or (not platform and io.open("/usr/bin/osascript", "r")) then
    local function quote(text)
      return '"' .. tostring(text):gsub("\\", "\\\\"):gsub('"', '\\"') .. '"'
    end
    rex.exec({
      "osascript", "-e",
      "display notification " .. quote(body) .. " with title " .. quote(title),
    })
    return
  end
  local found = rex.exec({ "sh", "-c", "command -v notify-send" })
  if found and found.ok then
    rex.exec({ "notify-send", title, body })
  end
end

function M.warn_remote_control(cfg)
  local t = strings.resolve(cfg and cfg.locale)
  log("warn", t.remote_body)
  notify(t.remote_title, t.remote_body)
end

-- Ask Rex.app to show this session and window. Live grouping passes the tab
-- that just moved. The shortcut passes the tab named by the action context.
function M.select_on_app(session_id, window_id, collapse_others)
  if not session_id then return end
  local args = { session_id = session_id, window_id = window_id }
  local clients = M.app_clients()
  local selected = false
  local last_err = nil
  for _, app in ipairs(clients) do
    local ok, _, err = pcall(rex.call, "client.perform", {
      client_id = app,
      action = "session.select",
      args = args,
    })
    if ok and not err then
      selected = true
      if collapse_others then
        pcall(rex.call, "client.perform", {
          client_id = app,
          action = "session.collapse_others",
          args = { session_id = session_id },
        })
      end
    else
      last_err = err or "select failed"
    end
  end
  if selected then return end
  if #clients > 0 then
    log("warn", "could not keep the current tab selected: " .. tostring(last_err))
    return
  end
  if rex.client and rex.client.queue then
    pcall(function()
      rex.client.queue("session.select", args)
      if collapse_others then
        rex.client.queue("session.collapse_others", { session_id = session_id })
      end
    end)
  end
end

function M.restore(plan, collapse_others)
  local focus_sid = nil
  if plan.active_window_id then
    local list_res = rex.call("session.list")
    for _, s in ipairs((list_res and list_res.sessions) or {}) do
      local view = rex.call("session.view", { session_id = s.session_id })
      for _, win in ipairs((view and view.windows) or {}) do
        if win.window_id == plan.active_window_id then
          focus_sid = s.session_id
          break
        end
      end
      if focus_sid then break end
    end
    if focus_sid then
      pcall(rex.call, "session.focus_window", {
        session_id = focus_sid,
        window_id = plan.active_window_id,
      })
    end
  end
  if not focus_sid then
    focus_sid = plan.current_session_id
  end
  M.select_on_app(focus_sid, plan.active_window_id, collapse_others)
  return focus_sid
end

return M
