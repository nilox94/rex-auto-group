-- ============================================================================
--  rex-tidy-sidebar
--  One-shortcut sidebar organizer for Rex (https://www.superlogical.com/rex)
--  Groups scattered tabs into project sessions, and optionally collapses
--  other sessions — without ever closing a running tab or pane.
--
--  License: MIT
-- ============================================================================

local M = {}

local STRINGS = {
  en = {
    action_title = "Tidy Sidebar Sessions",
    action_desc = "Group scattered tabs into project sessions, and optionally collapse others",
    pick_title = "Tidy Sidebar Sessions",
    pick_placeholder = "Choose how to organize (Esc to cancel — never closes running tabs)",
    opt_tidy_only_title = "Organize by project (keep all expanded)",
    opt_tidy_only_sub = "Group sessions without collapsing the sidebar",
    opt_tidy_collapse_title = "Organize by project & collapse others",
    opt_tidy_collapse_sub = "Group sessions and collapse non-active ones",
    opt_collapse_only_title = "Collapse other sessions only",
    opt_collapse_only_sub = "Keep current sessions as-is and fold non-active ones",
    badge_default = "Default",
    preview_fmt = "%d tabs -> %s",
    preview_more = "+%d more",
    preview_none = "already tidy",
    preview_move = "move %s: %s -> %s",
    preview_create = "create %s",
    preview_rename = "rename %s -> %s",
    preview_destroy = "destroy %s",
    preview_label = "label %s -> %s",
    preview_skip = "skip %s: %s",
    skip_panes = "panes disagree",
    err_list_sessions = "Failed to list sessions: ",
    err_attach_all = "Failed to attach to every session: ",
    err_view_session = "Failed to view session %s: ",
    remote_title = "Tidy Sidebar",
    remote_body = "Turn on Remote Control in Rex Settings → General. Auto-tidy needs it to keep the current tab selected after a directory change.",
  },
  zh = {
    action_title = "整理侧边栏会话 (Tidy Sidebar)",
    action_desc = "按项目目录自动归类标签页，并可选择折叠其他会话",
    pick_title = "整理侧边栏会话",
    pick_placeholder = "选择整理方式（Esc 取消，不会关闭任何正在运行的标签页）",
    opt_tidy_only_title = "按项目整理（保持全部展开）",
    opt_tidy_only_sub = "仅归类会话，不折叠侧边栏",
    opt_tidy_collapse_title = "按项目整理并折叠其他会话",
    opt_tidy_collapse_sub = "归类会话，并收起非当前会话",
    opt_collapse_only_title = "仅折叠其他会话",
    opt_collapse_only_sub = "不改动现有会话和标签页分组",
    badge_default = "默认",
    preview_fmt = "%d 个标签页 → %s",
    preview_more = "等共 %d 组",
    preview_none = "已经整理好",
    preview_move = "移动 %s：%s → %s",
    preview_create = "创建 %s",
    preview_rename = "重命名 %s → %s",
    preview_destroy = "删除 %s",
    preview_label = "标记 %s → %s",
    preview_skip = "跳过 %s：%s",
    skip_panes = "分栏目录不一致",
    err_list_sessions = "无法读取会话列表: ",
    err_attach_all = "无法连接全部会话: ",
    err_view_session = "无法读取会话 %s: ",
    remote_title = "整理侧边栏",
    remote_body = "请在 Rex 设置 → 通用 中打开远程控制。自动整理需要它，才能在切换目录后继续停留在当前标签页。",
  },
}

local SHELL_NAMES = {
  zsh = true, bash = true, fish = true, sh = true, dash = true,
  ksh = true, tcsh = true, csh = true, nu = true, pwsh = true,
  powershell = true, login = true,
}

local function resolve_locale(locale)
  if locale == "zh" or locale == "zh-CN" or locale == "zh_CN" then
    return STRINGS.zh
  end
  if locale == "en" then
    return STRINGS.en
  end
  if locale == "auto" or locale == nil then
    local env_lang = os.getenv("LC_ALL") or os.getenv("LANG") or ""
    if env_lang:lower():match("^zh") then
      return STRINGS.zh
    end
  end
  return STRINGS.en
end

local function trim_trailing_slash(path)
  if not path or path == "" then return nil end
  if path == "/" then return "/" end
  return (path:gsub("/+$", ""))
end

local function parent_dir(path)
  if not path or path == "" or path == "/" then return nil end
  local parent = path:match("^(.*)/[^/]+$")
  if not parent or parent == "" then return "/" end
  return parent
end

local function basename(path)
  if not path or path == "" then return nil end
  if path == "/" then return "/" end
  return path:match("([^/]+)$")
end

local function default_file_exists(path)
  local f = io.open(path, "r")
  if f then
    f:close()
    return true
  end
  return false
end

local function make_set(list)
  local set = {}
  for _, v in ipairs(list or {}) do
    set[v] = true
  end
  return set
end

local function url_decode(s)
  if not s then return nil end
  return (s:gsub("%%(%x%x)", function(hex)
    return string.char(tonumber(hex, 16))
  end))
end

function M._parse_pwd(value)
  if not value or value == "" then return nil end
  if value:sub(1, 7) ~= "file://" then
    return trim_trailing_slash(value)
  end
  local rest = url_decode(value:sub(8))
  if not rest or rest == "" then return nil end
  if rest:sub(1, 1) == "/" then
    return trim_trailing_slash(rest)
  end
  local path = rest:match("^[^/]+(/.*)$")
  return trim_trailing_slash(path)
end

function M._is_auto_session_label(label)
  if not label or label == "" then return true end
  if label:match("^Window %x+$") then return true end
  -- Rex picks labels such as quiet-meadow when none is given.
  if label:match("^[a-z]+%-[a-z]+$") then return true end
  return false
end

function M._is_default_window_label(label)
  if not label or label == "" then return true end
  return label:match("^Window %x+$") ~= nil
end

local function process_name(proc)
  if not proc then return nil end
  local name = proc.name or proc.argv0 or ""
  name = name:gsub("^%-", "")
  return name:lower()
end

local function is_shell_process(proc)
  local name = process_name(proc)
  return name and SHELL_NAMES[name] or false
end

local function shell_cwd(proc)
  if not proc then return nil end
  if is_shell_process(proc.child) and proc.child.cwd and proc.child.cwd ~= "" then
    return proc.child.cwd
  end
  for _, anc in ipairs(proc.ancestors or {}) do
    if is_shell_process(anc) and anc.cwd and anc.cwd ~= "" then
      return anc.cwd
    end
  end
  if is_shell_process(proc.foreground) and proc.foreground.cwd and proc.foreground.cwd ~= "" then
    return proc.foreground.cwd
  end
  return nil
end

local function find_git_root(dir, home, file_exists)
  local cur = trim_trailing_slash(dir)
  local norm_home = trim_trailing_slash(home)
  local depth = 0
  while cur and cur ~= "/" and cur ~= "" and depth < 20 do
    if norm_home and cur == norm_home then
      return nil
    end
    if file_exists(cur .. "/.git/HEAD") or file_exists(cur .. "/.git") then
      return cur
    end
    local p = parent_dir(cur)
    if not p or p == cur then break end
    cur = p
    depth = depth + 1
  end
  return nil
end

function M._group_identity_from_cwd(cwd, home, cfg)
  cfg = cfg or {}
  local file_exists = cfg._file_exists or default_file_exists
  local parsed = M._parse_pwd(cwd)
  local norm_cwd = trim_trailing_slash(parsed)
  if not norm_cwd then return nil end

  local aliases = cfg.aliases or {}
  if aliases[norm_cwd] then
    return { alias = aliases[norm_cwd], target_dir = norm_cwd }
  end

  local norm_home = trim_trailing_slash(home)
  if norm_home and norm_cwd == norm_home then
    return { home = true, target_dir = norm_cwd, base = cfg.home_label or "Home" }
  end

  local target_dir = norm_cwd
  if (cfg.group_by or "git_root") == "git_root" then
    local git_root = find_git_root(norm_cwd, norm_home, file_exists)
    if git_root then
      target_dir = git_root
    end
  end

  if aliases[target_dir] then
    return { alias = aliases[target_dir], target_dir = target_dir }
  end

  local name = basename(target_dir)
  if not name or name == "" or name == "/" then
    return { root = true, target_dir = target_dir, base = cfg.root_label or "Root" }
  end

  if aliases[name] then
    return { alias = aliases[name], target_dir = target_dir }
  end

  return { target_dir = target_dir, base = name }
end

function M._group_name_from_cwd(cwd, home, cfg)
  local identity = M._group_identity_from_cwd(cwd, home, cfg)
  if not identity then return nil end
  return identity.alias or identity.base
end

local function path_suffix(path, parts)
  local bits = {}
  local cur = path
  for _ = 1, parts do
    local name = basename(cur)
    if not name then break end
    table.insert(bits, 1, name)
    cur = parent_dir(cur)
    if not cur then break end
  end
  return table.concat(bits, "/")
end

function M._assign_group_names(identities, cfg)
  cfg = cfg or {}
  local names = {}
  local dirs_by_base = {}

  for i, identity in ipairs(identities) do
    if not identity then
      names[i] = nil
    elseif identity.alias then
      names[i] = identity.alias
    elseif identity.home or identity.root then
      names[i] = identity.base
    else
      names[i] = identity.base
      local set = dirs_by_base[identity.base]
      if not set then
        set = {}
        dirs_by_base[identity.base] = set
      end
      set[identity.target_dir] = true
    end
  end

  for i, identity in ipairs(identities) do
    if identity and not identity.alias and not identity.home and not identity.root then
      local dirs = dirs_by_base[identity.base]
      local count = 0
      if dirs then
        for _ in pairs(dirs) do count = count + 1 end
      end
      if count > 1 then
        local parts = 2
        local candidate = path_suffix(identity.target_dir, parts)
        while parts < 8 do
          local unique = true
          for dir in pairs(dirs) do
            if dir ~= identity.target_dir and path_suffix(dir, parts) == candidate then
              unique = false
              break
            end
          end
          if unique then break end
          parts = parts + 1
          candidate = path_suffix(identity.target_dir, parts)
        end
        names[i] = candidate
      end
    end
  end

  return names
end

local function window_contains_block(win, block_id)
  if not win or not block_id then return false end
  if win.focused_block_id == block_id then return true end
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
  local cwd = M._parse_pwd(pwd_res and (pwd_res.pwd or pwd_res.path or pwd_res.dir))
  if not cwd then
    cwd = shell_cwd(proc)
  end
  if not cwd and proc and proc.child and proc.child.cwd and proc.child.cwd ~= "" then
    cwd = proc.child.cwd
  end
  if not cwd and proc and proc.foreground and proc.foreground.cwd and proc.foreground.cwd ~= "" then
    cwd = proc.foreground.cwd
  end
  return cwd, home
end

local function detect_window_identity(session_id, session_label, win, cfg)
  local blocks = terminal_blocks(win)
  if #blocks == 0 then
    return {
      fallback = session_label ~= "" and session_label or "Other",
    }, nil
  end

  local identities = {}
  local homes = {}
  for _, blk in ipairs(blocks) do
    local cwd, home = detect_block_cwd(session_id, blk.block_id)
    homes[#homes + 1] = home
    table.insert(identities, M._group_identity_from_cwd(cwd, home, cfg) or {
      fallback = session_label ~= "" and session_label or "Other",
    })
  end

  local first = identities[1]
  for i = 2, #identities do
    local other = identities[i]
    local same = (first.alias or first.base or first.fallback) == (other.alias or other.base or other.fallback)
      and first.target_dir == other.target_dir
    if not same then
      return nil, "panes"
    end
  end

  return first, nil
end

local function attach_all(t)
  local _, err = rex.call("session.attach_all", { event_scope = "session" })
  if err then
    return nil, t.err_attach_all .. tostring(err)
  end
  return true
end

function M._scan_workspace(current_session_id, cfg, focus_block_id)
  cfg = cfg or {}
  local t = resolve_locale(cfg.locale)
  local ignore_set = make_set(cfg.ignore_sessions)

  local attached, attach_err = attach_all(t)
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
    local view, view_err = rex.call("session.view", { session_id = s.session_id })
    if not view then
      return nil, string.format(t.err_view_session, s.label or s.session_id) .. tostring(view_err)
    end

    local label = view.label or s.label or ""
    if ignore_set[label] then
      ignored_session_ids[s.session_id] = true
      if s.session_id == current_session_id then
        active_in_ignored = true
        active_window_id = view.active_window_id
      end
      if focus_block_id then
        for _, win in ipairs(view.windows or {}) do
          if window_contains_block(win, focus_block_id) then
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
        if focus_block_id and window_contains_block(win, focus_block_id) then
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

  local identities = {}
  for i, item in ipairs(pending) do
    identities[i] = item.identity
  end
  local names = M._assign_group_names(identities, cfg)

  local all_windows = {}
  local groups = {}
  local group_order = {}

  for i, item in ipairs(pending) do
    local group = names[i]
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

local function session_by_id(plan, session_id)
  for _, s in ipairs(plan.sessions) do
    if s.session_id == session_id then
      return s
    end
  end
  return nil
end

local function window_display(win)
  if win.label and win.label ~= "" then
    return win.label
  end
  return win.window_id
end

function M._build_actions(plan, cfg)
  cfg = cfg or {}
  local rename = cfg.rename ~= false
  local label_windows = cfg.label_windows ~= false
  local cleanup_empty = (cfg.cleanup_empty ~= false)
  local claimed = {}
  local target_for_group = {}
  local actions = {
    creates = {},
    renames = {},
    moves = {},
    labels = {},
    destroys = {},
    skips = {},
    targets = {},
  }

  for _, win in ipairs(plan.windows) do
    if win.skip then
      table.insert(actions.skips, {
        window_id = win.window_id,
        label = window_display(win),
        reason = win.skip,
      })
    end
  end

  for _, name in ipairs(plan.group_order) do
    for _, s in ipairs(plan.sessions) do
      if not claimed[s.session_id] and s.label == name then
        claimed[s.session_id] = name
        target_for_group[name] = s.session_id
        break
      end
    end
  end

  if rename then
    for _, name in ipairs(plan.group_order) do
      if not target_for_group[name] then
        local g = plan.groups[name]
        local best_sid, best_count = nil, 0
        for sid, count in pairs(g.source_session_counts) do
          local s = session_by_id(plan, sid)
          if s and not claimed[sid] and M._is_auto_session_label(s.label) and count > best_count then
            best_sid = sid
            best_count = count
          end
        end
        if best_sid then
          claimed[best_sid] = name
          target_for_group[name] = best_sid
          local s = session_by_id(plan, best_sid)
          table.insert(actions.renames, {
            session_id = best_sid,
            from = s and s.label or "",
            to = name,
          })
        end
      end
    end
  end

  for _, name in ipairs(plan.group_order) do
    if not target_for_group[name] then
      table.insert(actions.creates, { label = name })
      target_for_group[name] = "create:" .. name
    end
  end

  actions.targets = target_for_group

  local remaining = {}
  for _, s in ipairs(plan.sessions) do
    remaining[s.session_id] = s.window_count
  end

  for _, name in ipairs(plan.group_order) do
    local target_sid = target_for_group[name]
    for _, w in ipairs(plan.groups[name].windows) do
      if w.session_id ~= target_sid then
        table.insert(actions.moves, {
          window_id = w.window_id,
          label = window_display(w),
          from_session_id = w.session_id,
          from_label = w.session_label,
          to_session_id = target_sid,
          to_label = name,
        })
        remaining[w.session_id] = (remaining[w.session_id] or 1) - 1
        if type(target_sid) == "string" and not target_sid:match("^create:") then
          remaining[target_sid] = (remaining[target_sid] or 0) + 1
        end
      end
      if label_windows and M._is_default_window_label(w.label) and w.label ~= name then
        table.insert(actions.labels, {
          window_id = w.window_id,
          session_id = w.session_id,
          from = w.label,
          to = name,
        })
      end
    end
  end

  if cleanup_empty then
    for _, s in ipairs(plan.sessions) do
      if (remaining[s.session_id] or 0) == 0 then
        table.insert(actions.destroys, {
          session_id = s.session_id,
          label = s.label,
        })
      end
    end
  end

  return actions
end

function M._format_preview(plan, cfg)
  local t = resolve_locale(cfg and cfg.locale)
  local sep = (t == STRINGS.zh) and "、" or ", "
  local parts = {}
  local max_show = 5
  for i, name in ipairs(plan.group_order) do
    if i <= max_show then
      table.insert(parts, string.format("%s(%d)", name, #plan.groups[name].windows))
    else
      local remain = (t == STRINGS.zh) and #plan.group_order or (#plan.group_order - max_show)
      table.insert(parts, string.format(t.preview_more, remain))
      break
    end
  end

  local summary = string.format(t.preview_fmt, #plan.windows, table.concat(parts, sep))
  local actions = plan.actions or M._build_actions(plan, cfg)
  local lines = { summary }
  local function add(line)
    table.insert(lines, line)
  end

  for _, item in ipairs(actions.moves) do
    add(string.format(t.preview_move, item.label, item.from_label, item.to_label))
  end
  for _, item in ipairs(actions.creates) do
    add(string.format(t.preview_create, item.label))
  end
  for _, item in ipairs(actions.renames) do
    add(string.format(t.preview_rename, item.from ~= "" and item.from or item.session_id, item.to))
  end
  for _, item in ipairs(actions.destroys) do
    add(string.format(t.preview_destroy, item.label ~= "" and item.label or item.session_id))
  end
  for _, item in ipairs(actions.labels) do
    add(string.format(t.preview_label, item.from ~= "" and item.from or item.window_id, item.to))
  end
  for _, item in ipairs(actions.skips) do
    local reason = item.reason == "panes" and t.skip_panes or item.reason
    add(string.format(t.preview_skip, item.label, reason))
  end

  if #lines == 1 then
    add(t.preview_none)
  end
  return table.concat(lines, "\n")
end

local function find_app_client()
  local list = rex.call("client.list", { kinds = { "app" } })
  for _, client in ipairs((list and list.clients) or {}) do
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

local function remote_control_setting()
  if not rex.exec then return nil end
  local r = rex.exec({ "defaults", "read", "com.superlogical.rex", "rex.client.remoteControl" })
  if not r or not r.ok or not r.stdout then return nil end
  local value = r.stdout:gsub("%s+", "")
  if value == "0" or value == "false" then return false end
  if value == "1" or value == "true" then return true end
  return nil
end

function M._remote_control_enabled()
  local setting = remote_control_setting()
  if setting ~= nil then return setting end
  local app = find_app_client()
  if not app then return nil end
  local _, err = rex.call("client.perform", {
    client_id = app,
    action = "session.expand",
    args = {},
    timeout_ms = 3000,
  })
  if not err then return true end
  if remote_control_refused(err) then return false end
  return true
end

local function applescript_quote(text)
  return '"' .. tostring(text):gsub("\\", "\\\\"):gsub('"', '\\"') .. '"'
end

local function notify_remote_control(cfg)
  local t = resolve_locale(cfg and cfg.locale)
  if rex.log then
    rex.log("warn", "tidy_sidebar: " .. t.remote_body)
  end
  if rex.exec then
    rex.exec({
      "osascript", "-e",
      "display notification " .. applescript_quote(t.remote_body)
        .. " with title " .. applescript_quote(t.remote_title),
    })
  end
end

local function shown_window()
  if not rex.exec then return nil end
  local r = rex.exec({
    "osascript", "-e",
    'tell application "System Events" to tell process "Rex" to get name of front window',
  })
  if not r or not r.ok or not r.stdout then return nil end
  local title = r.stdout:gsub("%s+$", "")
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

local function select_on_app(session_id, window_id, collapse_others)
  if not session_id then return end
  local app = find_app_client()
  local args = { session_id = session_id, window_id = window_id }
  if app then
    local _, err = rex.call("client.perform", {
      client_id = app,
      action = "session.select",
      args = args,
    })
    if err and rex.log then
      rex.log("warn", "tidy_sidebar: could not keep the current tab selected: " .. tostring(err))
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

local function restore_focus(plan, collapse_others)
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
  select_on_app(focus_sid, plan.active_window_id, collapse_others)
  return focus_sid
end

function M._execute_tidy(plan, collapse_others, cfg)
  cfg = cfg or {}
  local actions = plan.actions or M._build_actions(plan, cfg)
  local stats = {
    moved = 0,
    created = 0,
    renamed = 0,
    destroyed = 0,
    labeled = 0,
    skipped = #actions.skips,
    groups = #plan.group_order,
  }

  if #plan.windows == 0 then
    return stats
  end

  local target_for_group = {}
  for name, sid in pairs(actions.targets) do
    target_for_group[name] = sid
  end

  for _, item in ipairs(actions.renames) do
    local _, err = rex.call("session.set_label", {
      session_id = item.session_id,
      label = item.to,
    })
    if not err then
      stats.renamed = stats.renamed + 1
    end
  end

  for _, item in ipairs(actions.creates) do
    local created, err = rex.call("session.create", { label = item.label })
    if created and created.session_id then
      target_for_group[item.label] = created.session_id
      stats.created = stats.created + 1
    elseif rex.log then
      rex.log("warn", "tidy_sidebar: failed to create session " .. item.label .. ": " .. tostring(err))
    end
  end

  for _, item in ipairs(actions.moves) do
    local target_sid = target_for_group[item.to_label]
    if target_sid and not tostring(target_sid):match("^create:") then
      local is_active = plan.active_window_id ~= nil and item.window_id == plan.active_window_id
      local _, err = rex.call("session.transfer_window", {
        session_id = item.from_session_id,
        window_id = item.window_id,
        to_session_id = target_sid,
        focus = is_active,
      })
      if not err then
        stats.moved = stats.moved + 1
      elseif rex.log then
        rex.log("warn", "tidy_sidebar: failed to transfer window " .. item.window_id .. ": " .. tostring(err))
      end
    end
  end

  for _, item in ipairs(actions.labels) do
    local sid = item.session_id
    for _, move in ipairs(actions.moves) do
      if move.window_id == item.window_id then
        sid = target_for_group[move.to_label] or sid
        break
      end
    end
    local _, err = rex.call("session.set_window_label", {
      session_id = sid,
      window_id = item.window_id,
      label = item.to,
    })
    if not err then
      stats.labeled = stats.labeled + 1
    end
  end

  for _, item in ipairs(actions.destroys) do
    local view = rex.call("session.view", { session_id = item.session_id })
    if view and #(view.windows or {}) == 0 then
      local _, err = rex.call("session.destroy", { session_id = item.session_id })
      if not err then
        stats.destroyed = stats.destroyed + 1
      end
    end
  end

  restore_focus(plan, collapse_others)
  return stats
end

local function find_window_for_block(plan, session_id, block_id, window_id)
  for _, win in ipairs(plan.windows) do
    if window_id and win.window_id == window_id then
      return win
    end
  end
  if not block_id then return nil end
  local view = rex.call("session.view", { session_id = session_id })
  for _, win in ipairs((view and view.windows) or {}) do
    if window_contains_block(win, block_id) then
      for _, item in ipairs(plan.windows) do
        if item.window_id == win.window_id then
          return item
        end
      end
    end
  end
  return nil
end

local function session_labeled(plan, label)
  for _, s in ipairs(plan.sessions) do
    if s.label == label then
      return s.session_id
    end
  end
  return nil
end

local function ensure_session(plan, label, stats)
  local sid = session_labeled(plan, label)
  if sid then return sid end
  local created, err = rex.call("session.create", { label = label })
  if not created or not created.session_id then
    return nil, err or "create failed"
  end
  table.insert(plan.sessions, { session_id = created.session_id, label = label, window_count = 0 })
  stats.created = stats.created + 1
  return created.session_id
end

local function destroy_if_empty(session_id, cfg, stats)
  if cfg.cleanup_empty == false then return end
  local view = rex.call("session.view", { session_id = session_id })
  if view and #(view.windows or {}) == 0 then
    local _, err = rex.call("session.destroy", { session_id = session_id })
    if not err then
      stats.destroyed = stats.destroyed + 1
    end
  end
end

local function maybe_label_window(cfg, win, session_id, group, previous_label, stats)
  if cfg.label_windows == false then return end
  local should = M._is_default_window_label(win.label) or (previous_label and win.label == previous_label)
  if should and win.label ~= group then
    local _, err = rex.call("session.set_window_label", {
      session_id = session_id,
      window_id = win.window_id,
      label = group,
    })
    if not err then
      stats.labeled = stats.labeled + 1
      win.label = group
    end
  end
end

local function move_window(win, to_sid, focus, stats)
  if win.session_id == to_sid then return true end
  local _, err = rex.call("session.transfer_window", {
    session_id = win.session_id,
    window_id = win.window_id,
    to_session_id = to_sid,
    focus = focus and true or false,
  })
  if err then
    return nil, err
  end
  stats.moved = stats.moved + 1
  win.session_id = to_sid
  return true
end

function M._auto_place(cfg, ctx, ev)
  cfg = cfg or {}
  ctx = ctx or {}
  ev = ev or {}
  local plan, err = M._scan_workspace(ctx.session_id or rex.session_id, cfg, ctx.block_id)
  if not plan then
    if rex.log then
      rex.log("error", "tidy_sidebar: " .. tostring(err))
    end
    return { error = err }
  end

  if plan.active_in_ignored then
    return { skipped = "ignored" }
  end

  local win = find_window_for_block(plan, ctx.session_id, ctx.block_id, ev.window_id)
  if not win then
    return { skipped = "missing" }
  end
  if win.skip then
    return { skipped = win.skip, window_id = win.window_id }
  end

  local stats = {
    moved = 0,
    created = 0,
    labeled = 0,
    destroyed = 0,
    renamed = 0,
    window_id = win.window_id,
    group = win.group,
  }

  local shown = shown_window()
  local follow = shown ~= nil and shown == win.window_id

  local target_sid, create_err = ensure_session(plan, win.group, stats)
  if not target_sid then
    return { error = create_err }
  end

  if win.session_id ~= target_sid then
    local from_sid = win.session_id
    local ok, move_err = move_window(win, target_sid, follow, stats)
    if not ok then
      return { error = move_err }
    end
    destroy_if_empty(from_sid, cfg, stats)
  end

  maybe_label_window(cfg, win, target_sid, win.group, win.session_label, stats)

  if follow then
    rex.call("session.focus_window", {
      session_id = target_sid,
      window_id = win.window_id,
    })
    select_on_app(target_sid, win.window_id, M._auto_tidy_mode(cfg) == "tidy_and_collapse")
  end
  return stats
end

function M._auto_cleanup(cfg, ctx)
  cfg = cfg or {}
  if cfg.cleanup_empty == false then
    return { destroyed = 0 }
  end
  local t = resolve_locale(cfg.locale)
  local attached, attach_err = attach_all(t)
  if not attached then
    return { error = attach_err }
  end
  local sid = (ctx and ctx.session_id) or rex.session_id
  local view = rex.call("session.view", { session_id = sid })
  if view and #(view.windows or {}) == 0 then
    local ignore_set = make_set(cfg.ignore_sessions)
    if not ignore_set[view.label or ""] then
      local _, err = rex.call("session.destroy", { session_id = sid })
      if not err then
        return { destroyed = 1 }
      end
    end
  end
  return { destroyed = 0 }
end

local function configured_mode(cfg)
  local mode = cfg and cfg.default_mode
  if type(mode) ~= "string" or mode == "" then
    return nil
  end
  return mode
end

local function auto_tidy_enabled(cfg)
  return cfg and cfg.auto_tidy == true
end

function M._auto_tidy_mode(cfg)
  local mode = cfg and cfg.auto_tidy_mode
  if mode == "tidy_and_collapse" then
    return mode
  end
  return "tidy_only"
end

local function build_picker_items(preview, cfg, t)
  local default_mode = configured_mode(cfg)
  local short = preview:match("^[^\n]+") or preview
  local tidy_only = {
    id = "tidy_only",
    title = t.opt_tidy_only_title,
    subtitle = (default_mode == "tidy_only") and short or t.opt_tidy_only_sub,
    detail = (default_mode == "tidy_only") and t.badge_default or nil,
  }
  local tidy_collapse = {
    id = "tidy_and_collapse",
    title = t.opt_tidy_collapse_title,
    subtitle = (default_mode == "tidy_and_collapse") and short or t.opt_tidy_collapse_sub,
    detail = (default_mode == "tidy_and_collapse") and t.badge_default or nil,
  }
  local collapse_only = {
    id = "collapse_only",
    title = t.opt_collapse_only_title,
    subtitle = t.opt_collapse_only_sub,
  }

  if default_mode == "tidy_and_collapse" then
    return { tidy_collapse, tidy_only, collapse_only }
  end
  return { tidy_only, tidy_collapse, collapse_only }
end

function M._run(cfg, ctx, args)
  cfg = cfg or {}
  args = args or {}
  local t = resolve_locale(cfg.locale or "en")
  local current_sid = (ctx and ctx.session_id) or rex.session_id
  local focus_block_id = (ctx and ctx.block_id) or rex.block_id
  local plan, err = M._scan_workspace(current_sid, cfg, focus_block_id)
  if not plan then
    if rex.log then
      rex.log("error", "tidy_sidebar: " .. tostring(err))
    end
    return { error = err }
  end
  plan.actions = M._build_actions(plan, cfg)

  local mode = args.mode
  if mode == "preview" then
    local summary = {}
    for _, name in ipairs(plan.group_order) do
      table.insert(summary, {
        group = name,
        count = #plan.groups[name].windows,
      })
    end
    return {
      preview = M._format_preview(plan, cfg),
      groups = summary,
      actions = plan.actions,
    }
  end

  if not mode or mode == "" then
    mode = configured_mode(cfg)
  end

  if not mode then
    local preview = M._format_preview(plan, cfg)
    local choice = rex.ui.pick{
      title = t.pick_title,
      placeholder = t.pick_placeholder,
      items = build_picker_items(preview, cfg, t),
    }
    if not choice then
      return { cancelled = true }
    end
    mode = choice
  end

  if mode == "collapse_only" then
    if rex.client and rex.client.queue then
      pcall(function()
        rex.client.queue("session.collapse_others", {
          session_id = current_sid,
        })
      end)
    end
    return { mode = "collapse_only", ok = true }
  end

  if mode ~= "tidy_only" and mode ~= "tidy_and_collapse" then
    mode = "tidy_only"
  end

  local collapse = (mode == "tidy_and_collapse")
  local stats = M._execute_tidy(plan, collapse, cfg)
  stats.mode = mode
  stats.preview = M._format_preview(plan, cfg)
  return stats
end

local function module_path()
  if debug and debug.getinfo then
    local info = debug.getinfo(module_path, "S")
    local src = info and info.source
    if src and src:sub(1, 1) == "@" then
      return src:sub(2)
    end
  end
  local config_home = os.getenv("XDG_CONFIG_HOME")
  if config_home and config_home ~= "" then
    return config_home .. "/rex/tidy_sidebar.lua"
  end
  local home = os.getenv("HOME")
  if home and home ~= "" then
    return home .. "/.config/rex/tidy_sidebar.lua"
  end
  return nil
end

local function module_dir()
  local path = module_path()
  if not path then return nil end
  return path:match("^(.*)/[^/]+$") or "."
end

local function watch_pid_path()
  local dir = module_dir()
  if not dir then return nil end
  return dir .. "/tidy_sidebar.watch.pid"
end

local function read_watch_pid()
  local path = watch_pid_path()
  if not path then return nil end
  local f = io.open(path, "r")
  if not f then return nil end
  local line = f:read("*l")
  f:close()
  return tonumber(line)
end

local function kill_bin()
  if io.open("/bin/kill", "r") then
    return "/bin/kill"
  end
  return "kill"
end

local function pid_alive(pid)
  if not pid or not rex.exec then return false end
  local r = rex.exec({ kill_bin(), "-0", tostring(pid) })
  return r and r.ok
end

local function stop_watcher()
  local pid = read_watch_pid()
  if pid and pid_alive(pid) then
    rex.exec({ kill_bin(), tostring(pid) })
  end
  local path = watch_pid_path()
  if path then
    os.remove(path)
  end
end

local function serializable_cfg(cfg)
  local out = {}
  for k, v in pairs(cfg or {}) do
    local tv = type(v)
    if tv == "string" or tv == "number" or tv == "boolean" or tv == "table" then
      out[k] = v
    end
  end
  return out
end

local function file_readable(path)
  local f = io.open(path, "r")
  if f then
    f:close()
    return true
  end
  return false
end

local function find_rex_bin()
  local candidates = {}
  local function add(path)
    if path and path ~= "" then
      table.insert(candidates, path)
    end
  end

  local bin_dir = os.getenv("REX_BIN_DIR")
  if bin_dir and bin_dir ~= "" then
    add(bin_dir .. "/rex")
  end

  if rex.exec then
    local r = rex.exec({ "sh", "-c", "command -v rex" })
    if r and r.ok and r.stdout then
      add((r.stdout:gsub("%s+$", "")))
    end
  end

  local home = os.getenv("HOME")
  if home and home ~= "" then
    add(home .. "/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex")
    add(home .. "/.local/bin/rex")
  end
  add("/Applications/Rex.app/Contents/Resources/rex")
  add("/Applications/Rex.app/Contents/MacOS/rex")
  add("/usr/local/bin/rex")
  add("/opt/homebrew/bin/rex")
  add("/usr/bin/rex")

  for _, path in ipairs(candidates) do
    if file_readable(path) then
      return path
    end
  end
  return "rex"
end

local function is_config_check()
  if not rex.exec then return false end
  local r = rex.exec({ "sh", "-c", "ps -o command= -p $PPID" })
  if not r or not r.stdout then return false end
  return r.stdout:find("config check", 1, true) ~= nil
end

local function start_watcher(cfg)
  stop_watcher()
  local script = module_path()
  if not script then
    if rex.log then
      rex.log("warn", "tidy_sidebar: cannot locate script for auto-tidy")
    end
    return
  end
  if not rex.json or not rex.exec or not rex.exec.start then
    if rex.log then
      rex.log("warn", "tidy_sidebar: auto-tidy needs rex.exec.start")
    end
    return
  end

  local payload, enc_err = rex.json.encode(serializable_cfg(cfg))
  if not payload then
    if rex.log then
      rex.log("warn", "tidy_sidebar: failed to encode watch config: " .. tostring(enc_err))
    end
    return
  end

  local h, start_err = rex.exec.start({
    find_rex_bin(), "do", "--all", script, "--args", payload,
  }, { detach = true, stdout = false, stderr = false })
  if not h then
    if rex.log then
      rex.log("warn", "tidy_sidebar: failed to start auto-tidy watcher: " .. tostring(start_err))
    end
    return
  end

  local path = watch_pid_path()
  if path and h.pid then
    local f = io.open(path, "w")
    if f then
      f:write(tostring(h.pid))
      f:close()
    end
  end
end

local function script_cfg()
  local cfg = {}
  if rex.args then
    for k, v in pairs(rex.args) do
      cfg[k] = v
    end
  end
  return cfg
end

function M.watch(cfg)
  cfg = cfg or script_cfg()
  if not auto_tidy_enabled(cfg) or not rex.on or not rex.after then
    return
  end

  local pending
  local pending_kind
  local anchor_ctx
  local anchor_ev
  local running = false
  local cooling = false

  local function run_now()
    if running then
      return
    end
    running = true
    local ctx = anchor_ctx or { session_id = rex.session_id, block_id = rex.block_id }
    local ev = anchor_ev or {}
    local kind = pending_kind
    anchor_ctx = nil
    anchor_ev = nil
    pending_kind = nil
    local ok, err = pcall(function()
      if kind == "closed" then
        M._auto_cleanup(cfg, ctx)
      else
        M._auto_place(cfg, ctx, ev)
      end
    end)
    running = false
    if not ok and rex.log then
      rex.log("error", "tidy_sidebar: auto-tidy failed: " .. tostring(err))
    end
    cooling = true
    rex.after(1.0, function()
      cooling = false
    end)
  end

  local function schedule(kind, ctx, ev)
    if running or cooling then
      return
    end
    if not anchor_ctx then
      anchor_ctx = {
        session_id = ctx.session_id,
        block_id = ctx.block_id,
      }
      anchor_ev = ev or {}
      pending_kind = kind
    end
    if pending then pending:cancel() end
    pending = rex.after(0.4, run_now)
  end

  rex.on("terminal.pwd_changed", function(ctx, ev)
    schedule("pwd", ctx, ev)
  end)
  rex.on("window_created", function(ctx, ev)
    schedule("created", ctx, ev)
  end)
  rex.on("window_closed", function(ctx, ev)
    schedule("closed", ctx, ev)
  end)
end

function M.setup(opts)
  local cfg = opts or {}
  local t = resolve_locale(cfg.locale or "en")
  local key = (cfg.key == nil) and "shift+cmd+o" or cfg.key

  rex.action{
    name = "tidy_sidebar",
    title = t.action_title,
    description = t.action_desc,
    category = "Session",
    keywords = "tidy organize sidebar group workspace 整理 侧边栏 归类",
    args = {
      mode = "string?",
    },
    run = function(ctx, args)
      return M._run(cfg, ctx, args)
    end,
  }

  if key and key ~= "" and key ~= false then
    rex.bind(key, "tidy_sidebar")
  end

  if rex.args == nil and not is_config_check() then
    if auto_tidy_enabled(cfg) then
      if M._remote_control_enabled() == false then
        notify_remote_control(cfg)
      end
      start_watcher(cfg)
    else
      stop_watcher()
    end
  end
end

local chunk = debug and debug.getinfo and debug.getinfo(1, "S")
if chunk and chunk.what == "main" then
  M.watch(script_cfg())
  return
end

return M
