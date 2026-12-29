local strings = require("autogroup.strings")

local M = {}

local function log(level, message)
  if rex.log then
    rex.log(level, "autogroup: " .. message)
  end
end

function M.app_client_records()
  local ok, list = pcall(rex.call, "client.list", { kinds = { "app" } })
  local clients = {}
  if not ok or not list then
    return clients
  end
  for _, client in ipairs(list.clients or {}) do
    if client.client_id and client.connection_state ~= "lost" then
      table.insert(clients, client)
    end
  end
  return clients
end

function M.app_clients()
  local clients = {}
  for _, client in ipairs(M.app_client_records()) do
    table.insert(clients, client.client_id)
  end
  return clients
end

local function pause()
  if rex.sleep then
    pcall(rex.sleep, 0.1)
  elseif rex.exec then
    pcall(rex.exec, { "sleep", "0.1" })
  end
end

local function trim(text)
  return (tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Rex.app keeps a claim on every tab it has shown. The window title is the
-- tab that is actually on screen, in the form "tab - session".
function M.app_window_title()
  if not rex.exec then
    return nil
  end
  local result = rex.exec({
    "osascript",
    "-e",
    'tell application "System Events" to tell process "Rex" to get name of front window',
  })
  if not result or not result.ok then
    return nil
  end
  local title = trim(result.stdout)
  if title == "" then
    return nil
  end
  return title
end

local function title_matches(title, window_label, session_label)
  if not title or title == "" then
    return false
  end
  session_label = session_label or ""
  window_label = window_label or ""
  if session_label ~= "" and title == session_label then
    return true
  end
  if window_label ~= "" and session_label ~= "" then
    return title == (window_label .. " - " .. session_label)
  end
  return false
end

local function owned_targets(apps)
  local owned = {}
  local list_res = rex.call("session.list")
  for _, session in ipairs((list_res and list_res.sessions) or {}) do
    local view = rex.call("session.view", { session_id = session.session_id })
    local session_label = (view and view.label) or session.label or ""
    for _, win in ipairs((view and view.windows) or {}) do
      for _, layer in ipairs(win.layers or {}) do
        for _, block in ipairs(layer.blocks or {}) do
          if block.owner and apps[block.owner] then
            table.insert(owned, {
              session_id = session.session_id,
              session_label = session_label,
              window_id = win.window_id,
              window_label = win.label or "",
              block_id = win.focused_block_id or block.block_id,
            })
          end
        end
      end
    end
  end
  return owned
end

local function match_title(title)
  local matches = {}
  local list_res = rex.call("session.list")
  for _, session in ipairs((list_res and list_res.sessions) or {}) do
    local view = rex.call("session.view", { session_id = session.session_id })
    local session_label = (view and view.label) or session.label or ""
    local windows = (view and view.windows) or {}
    if #windows == 0 and title_matches(title, "", session_label) then
      table.insert(matches, {
        session_id = session.session_id,
        window_id = view and view.active_window_id or nil,
        block_id = nil,
      })
    end
    for _, win in ipairs(windows) do
      if title_matches(title, win.label or "", session_label) then
        table.insert(matches, {
          session_id = session.session_id,
          window_id = win.window_id,
          block_id = win.focused_block_id,
        })
      end
    end
  end
  if #matches == 1 then
    return matches[1]
  end
  return nil
end

-- CLI grouping has no shortcut context, so this is how a rewrite finds the
-- visible tab. Ownership alone is not enough: Rex.app keeps the claim after
-- the tab is no longer on screen.
function M.visible_target()
  local apps = {}
  for _, client in ipairs(M.app_client_records()) do
    apps[client.client_id] = true
  end
  if not next(apps) then
    return nil
  end

  -- session.view needs an attached stream. A CLI rewrite has no session yet.
  pcall(rex.call, "session.attach_all", { event_scope = "all" })

  local title = M.app_window_title()
  if title then
    local matched = match_title(title)
    if matched then
      return matched
    end
  end

  local owned = owned_targets(apps)
  if #owned == 1 then
    return {
      session_id = owned[1].session_id,
      window_id = owned[1].window_id,
      block_id = owned[1].block_id,
    }
  end
  return nil
end

function M.wait_until_showing(session_id, window_id, timeout)
  if not session_id then
    return false
  end
  if #M.app_clients() == 0 then
    return true
  end
  timeout = timeout or 1.5
  local waited = 0
  while waited <= timeout do
    local visible = M.visible_target()
    if visible and visible.session_id == session_id then
      if not window_id or visible.window_id == window_id then
        return true
      end
    end
    pause()
    waited = waited + 0.1
  end
  return false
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
  if not ok then
    return nil, "probe failed"
  end
  return err == nil, err
end

-- Probe the app instead of reading a platform settings store. A refused
-- action means Remote Control is off; a missing app means unknown.
-- client.update.status reports state and does not change the sidebar.
-- session.expand is the fallback on older apps, and it can unfold a session.
function M.remote_control_enabled()
  local clients = M.app_clients()
  if #clients == 0 then
    return nil
  end
  local saw_refusal = false
  for _, app in ipairs(clients) do
    local enabled, err = perform_probe(app, "client.update.status")
    if enabled == nil then
      return nil
    end
    if not enabled and remote_control_refused(err) then
      saw_refusal = true
    elseif not enabled then
      local text = error_text(err)
      if text:find("not_supported", 1, true) or text:find("not supported", 1, true) then
        enabled, err = perform_probe(app, "session.expand")
        if enabled == nil then
          return nil
        end
        if not enabled and remote_control_refused(err) then
          saw_refusal = true
        end
      end
    end
  end
  if saw_refusal then
    return false
  end
  return true
end

local function notify(title, body)
  if not rex.exec then
    return
  end
  local host = rex.host and rex.host() or nil
  local platform = host and host.platform or nil
  if platform == "macos" or (not platform and io.open("/usr/bin/osascript", "r")) then
    local function quote(text)
      return '"' .. tostring(text):gsub("\\", "\\\\"):gsub('"', '\\"') .. '"'
    end
    rex.exec({
      "osascript",
      "-e",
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
  if not session_id then
    return
  end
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
  if selected then
    return
  end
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
      if focus_sid then
        break
      end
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
  M.wait_until_showing(focus_sid, plan.active_window_id)
  return focus_sid
end

return M
