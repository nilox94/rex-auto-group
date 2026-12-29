local names = require("autogroup.names")
local strings = require("autogroup.strings")

local M = {}

local function make_set(list)
  local set = {}
  for _, v in ipairs(list or {}) do
    set[v] = true
  end
  return set
end

function M.window_contains_block(win, block_id)
  if not win or not block_id then
    return false
  end
  if win.focused_block_id == block_id then
    return true
  end
  for _, layer in ipairs(win.layers or {}) do
    for _, blk in ipairs(layer.blocks or {}) do
      if blk.block_id == block_id then
        return true
      end
    end
  end
  return false
end

local function terminal_blocks(win)
  local blocks = {}
  for _, layer in ipairs(win.layers or {}) do
    for _, blk in ipairs(layer.blocks or {}) do
      if blk.creator_name == "com.superlogical.terminal" then
        table.insert(blocks, blk)
      end
    end
  end
  return blocks
end

local function detect_block_cwd(session_id, block_id)
  local proc = rex.call("block.method", {
    session_id = session_id,
    block_id = block_id,
    method = "process",
    args = {},
  })

  local home = proc and proc.home or nil
  local pwd_res = rex.call("block.method", {
    session_id = session_id,
    block_id = block_id,
    method = "pwd",
    args = {},
  })
  local cwd = names.parse_pwd(pwd_res and (pwd_res.pwd or pwd_res.path or pwd_res.dir))
  if not cwd then
    cwd = names.shell_cwd(proc)
  end
  if not cwd and proc and proc.child and proc.child.cwd and proc.child.cwd ~= "" then
    cwd = proc.child.cwd
  end
  if not cwd and proc and proc.foreground and proc.foreground.cwd and proc.foreground.cwd ~= "" then
    cwd = proc.foreground.cwd
  end
  return cwd, home
end

local function cfg_for_cwd(cfg, cwd, block_id)
  if not cfg or cfg._file_exists or not cwd or names.file_exists(cwd) then
    return cfg
  end
  if not (rex.exec and rex.exec.session and block_id) then
    return cfg
  end
  local wrapped = {}
  for k, v in pairs(cfg) do
    wrapped[k] = v
  end
  local cache = {}
  wrapped._file_exists = function(path)
    if cache[path] ~= nil then
      return cache[path]
    end
    if names.file_exists(path) then
      cache[path] = true
      return true
    end
    local result = rex.exec.session({ "test", "-e", path }, {
      block = block_id,
      timeout = 2,
    })
    cache[path] = result and result.ok or false
    return cache[path]
  end
  return wrapped
end

local function detect_window_identity(session_id, session_label, win, cfg)
  local blocks = terminal_blocks(win)
  if #blocks == 0 then
    return {
      fallback = session_label ~= "" and session_label or "Other",
    }, nil
  end

  local identities = {}
  for _, blk in ipairs(blocks) do
    local cwd, home = detect_block_cwd(session_id, blk.block_id)
    table.insert(
      identities,
      names.group_identity_from_cwd(cwd, home, cfg_for_cwd(cfg, cwd, blk.block_id))
        or {
          fallback = session_label ~= "" and session_label or "Other",
        }
    )
  end

  local first = identities[1]
  for i = 2, #identities do
    local other = identities[i]
    local same = (first.alias or first.base or first.fallback)
        == (other.alias or other.base or other.fallback)
      and first.target_dir == other.target_dir
    if not same then
      return nil, "panes"
    end
  end

  return first, nil
end

function M.attach_all(t)
  -- event_scope "session" drops block events. The live watcher hears
  -- terminal.pwd_changed, so a later scan must not replace that scope.
  local _, err = rex.call("session.attach_all", { event_scope = "all" })
  if err then
    return nil, t.err_attach_all .. tostring(err)
  end
  return true
end

local function view_session(session_id)
  local view, err = rex.call("session.view", { session_id = session_id })
  if view then
    return view, nil
  end
  view, err = rex.call("session.view", { session_id = session_id })
  return view, err
end

local function session_missing(err)
  local text = tostring(err or "")
  return text:find("session_not_found", 1, true) ~= nil or text:find("not_found", 1, true) ~= nil
end

function M.workspace(current_session_id, cfg, focus_block_id)
  cfg = cfg or {}
  local t = strings.resolve(cfg.locale)
  local ignore_set = make_set(cfg.ignore_sessions)

  local attached, attach_err = M.attach_all(t)
  if not attached then
    return nil, attach_err
  end

  local list_res, list_err = rex.call("session.list")
  if not list_res then
    return nil, t.err_list_sessions .. tostring(list_err)
  end

  local sessions = {}
  local ignored_session_ids = {}
  local pending = {}
  local active_window_id = nil
  local active_in_ignored = false

  for _, s in ipairs(list_res.sessions or {}) do
    local view, view_err = view_session(s.session_id)
    if not view then
      if session_missing(view_err) then
        -- The session closed while the workspace was being scanned.
      else
        return nil, string.format(t.err_view_session, s.label or s.session_id) .. tostring(view_err)
      end
    else
      local label = view.label or s.label or ""
      if ignore_set[label] then
        ignored_session_ids[s.session_id] = true
        if s.session_id == current_session_id then
          active_in_ignored = true
          active_window_id = view.active_window_id
        end
        if focus_block_id then
          for _, win in ipairs(view.windows or {}) do
            if M.window_contains_block(win, focus_block_id) then
              active_window_id = win.window_id
              active_in_ignored = true
            end
          end
        end
      else
        table.insert(sessions, {
          session_id = s.session_id,
          label = label,
          active_window_id = view.active_window_id,
          window_count = #(view.windows or {}),
        })

        if s.session_id == current_session_id and view.active_window_id then
          active_window_id = view.active_window_id
        end

        for _, win in ipairs(view.windows or {}) do
          if focus_block_id and M.window_contains_block(win, focus_block_id) then
            active_window_id = win.window_id
            active_in_ignored = false
          end
          local identity, skip = detect_window_identity(s.session_id, label, win, cfg)
          table.insert(pending, {
            session_id = s.session_id,
            session_label = label,
            window_id = win.window_id,
            label = win.label or "",
            identity = identity,
            skip = skip,
          })
        end
      end
    end
  end

  local identities = {}
  for i, item in ipairs(pending) do
    identities[i] = item.identity
  end
  local group_names = names.assign_group_names(identities)

  local all_windows = {}
  local groups = {}
  local group_order = {}

  for i, item in ipairs(pending) do
    local group = group_names[i]
    if not group or group == "" then
      group = item.session_label ~= "" and item.session_label or "Other"
    end
    if ignore_set[group] then
      group = group .. " (auto)"
    end

    local w_info = {
      session_id = item.session_id,
      session_label = item.session_label,
      window_id = item.window_id,
      label = item.label,
      group = group,
      skip = item.skip,
    }
    table.insert(all_windows, w_info)

    if not item.skip then
      if not groups[group] then
        groups[group] = {
          name = group,
          windows = {},
          source_session_counts = {},
        }
        table.insert(group_order, group)
      end
      local g = groups[group]
      table.insert(g.windows, w_info)
      g.source_session_counts[item.session_id] = (g.source_session_counts[item.session_id] or 0) + 1
    end
  end

  return {
    sessions = sessions,
    ignored_session_ids = ignored_session_ids,
    windows = all_windows,
    groups = groups,
    group_order = group_order,
    active_window_id = active_window_id,
    active_in_ignored = active_in_ignored,
    current_session_id = current_session_id,
  }
end

return M
