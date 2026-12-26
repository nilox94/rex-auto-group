local strings = require("auto_group.strings")

local M = {}

local function log(level, message)
  if rex.log then
    rex.log(level, "auto_group: " .. message)
  end
end

function M.find_app_client()
  local ok, list = pcall(rex.call, "client.list", { kinds = { "app" } })
  if not ok or not list then return nil end
  for _, client in ipairs(list.clients or {}) do
    if client.client_id then
      return client.client_id
    end
  end
  return nil
end

local function remote_control_refused(err)
  local text = tostring(err or "")
  return text:find("Remote Control", 1, true) ~= nil
    or text:find("not accepting actions", 1, true) ~= nil
end

-- Probe the app instead of reading a platform settings store. A refused
-- action means Remote Control is off; a missing app means unknown.
function M.remote_control_enabled()
  local app = M.find_app_client()
  if not app then return nil end
  local ok, _, err = pcall(rex.call, "client.perform", {
    client_id = app,
    action = "session.expand",
    args = {},
    timeout_ms = 3000,
  })
  if not ok then return nil end
  if not err then return true end
  if remote_control_refused(err) then return false end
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

local function front_window_title()
  if not rex.exec then return nil end
  local host = rex.host and rex.host() or nil
  local platform = host and host.platform or nil
  if platform == "macos" or (not platform and io.open("/usr/bin/osascript", "r")) then
    local r = rex.exec({
      "osascript", "-e",
      'tell application "System Events" to tell process "Rex" to get name of front window',
    })
    if r and r.ok and r.stdout and r.stdout ~= "" then
      return r.stdout:gsub("%s+$", "")
    end
  end
  local linux = rex.exec({ "sh", "-c", "command -v xdotool >/dev/null && xdotool getactivewindow getwindowname" })
  if linux and linux.ok and linux.stdout and linux.stdout ~= "" then
    return linux.stdout:gsub("%s+$", "")
  end
  return nil
end

-- Rex does not expose the app's selected session. Match the front window
-- title when the platform can read it. If it cannot, return nil and leave
-- the visible tab alone.
function M.shown_window()
  local title = front_window_title()
  if not title then return nil end
  local list = rex.call("session.list")
  local best, best_len = nil, -1
  for _, session in ipairs((list and list.sessions) or {}) do
    local label = session.label or ""
    local matched = title == label or title:sub(1, #label + 3) == label .. " - "
    if label ~= "" and matched and #label > best_len then
      best = session
      best_len = #label
    end
  end
  if not best then return nil end
  local view = rex.call("session.view", { session_id = best.session_id })
  return view and view.active_window_id or nil, best.session_id
end

function M.select_on_app(session_id, window_id, collapse_others)
  if not session_id then return end
  local app = M.find_app_client()
  local args = { session_id = session_id, window_id = window_id }
  if app then
    local _, err = rex.call("client.perform", {
      client_id = app,
      action = "session.select",
      args = args,
    })
    if err then
      log("warn", "could not keep the current tab selected: " .. tostring(err))
    end
    if collapse_others then
      rex.call("client.perform", {
        client_id = app,
        action = "session.collapse_others",
        args = { session_id = session_id },
      })
    end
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
      rex.call("session.focus_window", {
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
