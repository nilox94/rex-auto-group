-- ============================================================================
--  rex-tidy-sidebar
--  One-shortcut sidebar organizer for Rex (https://www.superlogical.com/rex)
--  Groups scattered tabs into project sessions, renames, sorts, and optionally
--  collapses other sessions — without ever closing a running tab or pane.
--
--  License: MIT
-- ============================================================================

local M = {}

local STRINGS = {
  en = {
    action_title = "Tidy Sidebar Sessions",
    action_desc = "Group scattered tabs into project sessions, rename, sort, and optionally collapse others",
    pick_title = "Tidy Sidebar Sessions",
    pick_placeholder = "Choose how to organize (Esc to cancel — never closes running tabs)",
    opt_tidy_only_title = "Organize by project (keep all expanded)",
    opt_tidy_only_sub = "Group, rename, and sort sessions without collapsing the sidebar",
    opt_tidy_collapse_title = "Organize by project & collapse others",
    opt_tidy_collapse_sub = "Group, rename, sort, and collapse non-active sessions",
    opt_collapse_only_title = "Collapse other sessions only",
    opt_collapse_only_sub = "Keep current sessions as-is and fold non-active ones",
    badge_default = "Default",
    preview_fmt = "%d tabs -> %s",
    preview_more = "+%d more",
    err_list_sessions = "Failed to list sessions: ",
  },
  zh = {
    action_title = "整理侧边栏会话 (Tidy Sidebar)",
    action_desc = "按项目目录自动归类标签页、规范命名、排序，并可选择折叠其他会话",
    pick_title = "整理侧边栏会话",
    pick_placeholder = "选择整理方式（Esc 取消，不会关闭任何正在运行的标签页）",
    opt_tidy_only_title = "按项目整理（保持全部展开）",
    opt_tidy_only_sub = "仅归类、重命名和排序，不折叠侧边栏",
    opt_tidy_collapse_title = "按项目整理并折叠其他会话",
    opt_tidy_collapse_sub = "归类、重命名、排序，并收起非当前会话",
    opt_collapse_only_title = "仅折叠其他会话",
    opt_collapse_only_sub = "不改动现有会话和标签页分组",
    badge_default = "默认",
    preview_fmt = "%d 个标签页 → %s",
    preview_more = "等共 %d 组",
    err_list_sessions = "无法读取会话列表: ",
  },
}

local function resolve_locale(locale)
  if locale == "zh" or locale == "zh-CN" or locale == "zh_CN" then
    return STRINGS.zh
  end
  if locale == "en" then
    return STRINGS.en
  end
  -- "auto" or nil: detect from environment, default to English
  if locale == "auto" then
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

function M._group_name_from_cwd(cwd, home, cfg)
  cfg = cfg or {}
  local file_exists = cfg._file_exists or default_file_exists
  local norm_cwd = trim_trailing_slash(cwd)
  if not norm_cwd then return nil end

  local aliases = cfg.aliases or {}
  if aliases[norm_cwd] then
    return aliases[norm_cwd]
  end

  local norm_home = trim_trailing_slash(home)
  if norm_home and norm_cwd == norm_home then
    return cfg.home_label or "Home"
  end

  local target_dir = norm_cwd
  if (cfg.group_by or "git_root") == "git_root" then
    local git_root = find_git_root(norm_cwd, norm_home, file_exists)
    if git_root then
      target_dir = git_root
    end
  end

  if aliases[target_dir] then
    return aliases[target_dir]
  end

  local name = basename(target_dir)
  if not name or name == "" or name == "/" then
    return cfg.root_label or "Root"
  end

  if aliases[name] then
    return aliases[name]
  end

  return name
end

local function find_primary_terminal_block(win)
  local focused_id = win.focused_block_id
  local first_terminal_id = nil

  for _, layer in ipairs(win.layers or {}) do
    for _, blk in ipairs(layer.blocks or {}) do
      if blk.creator_name == "com.superlogical.terminal" then
        if blk.block_id == focused_id then
          return blk.block_id
        end
        if not first_terminal_id then
          first_terminal_id = blk.block_id
        end
      end
    end
  end

  return first_terminal_id
end

local function detect_window_group(session_id, session_label, win, cfg)
  local block_id = find_primary_terminal_block(win)
  if not block_id then
    return session_label ~= "" and session_label or "Other"
  end

  local proc = rex.call("block.method", {
    session_id = session_id,
    block_id = block_id,
    method = "process",
    args = {},
  })

  local cwd = nil
  local home = nil

  if proc then
    home = proc.home
    if proc.foreground and proc.foreground.cwd and proc.foreground.cwd ~= "" then
      cwd = proc.foreground.cwd
    elseif proc.ancestors then
      for _, anc in ipairs(proc.ancestors) do
        if anc.cwd and anc.cwd ~= "" then
          cwd = anc.cwd
          break
        end
      end
    end
  end

  if not cwd then
    local pwd_res = rex.call("block.method", {
      session_id = session_id,
      block_id = block_id,
      method = "pwd",
      args = {},
    })
    if pwd_res then
      cwd = pwd_res.path or pwd_res.pwd or pwd_res.dir
    end
  end

  local group = M._group_name_from_cwd(cwd, home, cfg)
  if group and group ~= "" then
    return group
  end

  return session_label ~= "" and session_label or "Other"
end

function M._scan_workspace(current_session_id, cfg)
  cfg = cfg or {}
  local t = resolve_locale(cfg.locale)
  local ignore_set = make_set(cfg.ignore_sessions)

  -- Ensure this connection can inspect and manage every session on the server
  -- (CLI connections via `rex do` are only attached to one session by default)
  pcall(function()
    rex.call("session.attach_all", { event_scope = "session" })
  end)

  local list_res, list_err = rex.call("session.list")
  if not list_res then
    return nil, t.err_list_sessions .. tostring(list_err)
  end

  local sessions = {}
  local ignored_session_ids = {}
  local all_windows = {}
  local groups = {}
  local group_order = {}
  local active_window_id = nil
  local active_in_ignored = false

  for _, s in ipairs(list_res.sessions or {}) do
    local view = rex.call("session.view", { session_id = s.session_id })
    if view then
      local label = view.label or s.label or ""
      if ignore_set[label] then
        ignored_session_ids[s.session_id] = true
        if s.session_id == current_session_id then
          active_in_ignored = true
          active_window_id = view.active_window_id
        end
      else
        local s_info = {
          session_id = s.session_id,
          label = label,
          active_window_id = view.active_window_id,
          window_count = #(view.windows or {}),
        }
        table.insert(sessions, s_info)

        if s.session_id == current_session_id and view.active_window_id then
          active_window_id = view.active_window_id
        end

        for _, win in ipairs(view.windows or {}) do
          local group = detect_window_group(s.session_id, label, win, cfg)
          -- Avoid colliding with an ignored session's name
          if ignore_set[group] then
            group = group .. " (auto)"
          end

          local w_info = {
            session_id = s.session_id,
            window_id = win.window_id,
            label = win.label or "",
            group = group,
          }
          table.insert(all_windows, w_info)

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
          g.source_session_counts[s.session_id] = (g.source_session_counts[s.session_id] or 0) + 1
        end
      end
    end
  end

  local sort_mode = cfg.sort or "count_desc"
  table.sort(group_order, function(a, b)
    if sort_mode ~= "alpha" then
      local ca = #groups[a].windows
      local cb = #groups[b].windows
      if ca ~= cb then
        return ca > cb
      end
    end
    return a:lower() < b:lower()
  end)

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
  return string.format(t.preview_fmt, #plan.windows, table.concat(parts, sep))
end

function M._execute_tidy(plan, collapse_others, cfg)
  cfg = cfg or {}
  local cleanup_empty = (cfg.cleanup_empty ~= false)

  if #plan.windows == 0 then
    return { moved = 0, created = 0, renamed = 0, destroyed = 0, groups = 0 }
  end

  local claimed_sessions = {}
  local target_session_for_group = {}
  local stats = { moved = 0, created = 0, renamed = 0, destroyed = 0, groups = #plan.group_order }

  -- Pass 1: reuse sessions whose label already matches a target group name
  for _, name in ipairs(plan.group_order) do
    for _, s in ipairs(plan.sessions) do
      if not claimed_sessions[s.session_id] and s.label == name then
        claimed_sessions[s.session_id] = name
        target_session_for_group[name] = s.session_id
        break
      end
    end
  end

  -- Pass 2: reuse the unclaimed session holding the most tabs of a group and rename it
  for _, name in ipairs(plan.group_order) do
    if not target_session_for_group[name] then
      local g = plan.groups[name]
      local best_sid = nil
      local best_count = 0
      for sid, count in pairs(g.source_session_counts) do
        if not claimed_sessions[sid] and count > best_count then
          best_sid = sid
          best_count = count
        end
      end
      if best_sid then
        claimed_sessions[best_sid] = name
        target_session_for_group[name] = best_sid
        local _, err = rex.call("session.set_label", {
          session_id = best_sid,
          label = name,
        })
        if not err then
          stats.renamed = stats.renamed + 1
        end
      end
    end
  end

  -- Pass 3: create new sessions for remaining groups
  for _, name in ipairs(plan.group_order) do
    if not target_session_for_group[name] then
      local created, err = rex.call("session.create", { label = name })
      if created and created.session_id then
        claimed_sessions[created.session_id] = name
        target_session_for_group[name] = created.session_id
        stats.created = stats.created + 1
      else
        if rex.log then
          rex.log("warn", "tidy_sidebar: failed to create session " .. name .. ": " .. tostring(err))
        end
      end
    end
  end

  -- Pass 4: transfer windows to their target sessions (preserving processes & scrollback)
  local active_target_session_id = nil
  for _, name in ipairs(plan.group_order) do
    local target_sid = target_session_for_group[name]
    if target_sid then
      for _, w in ipairs(plan.groups[name].windows) do
        local is_active = (plan.active_window_id ~= nil and w.window_id == plan.active_window_id)
        if is_active then
          active_target_session_id = target_sid
        end
        if w.session_id ~= target_sid then
          local _, err = rex.call("session.transfer_window", {
            session_id = w.session_id,
            window_id = w.window_id,
            to_session_id = target_sid,
            focus = is_active,
          })
          if not err then
            stats.moved = stats.moved + 1
          elseif rex.log then
            rex.log("warn", "tidy_sidebar: failed to transfer window " .. w.window_id .. ": " .. tostring(err))
          end
        end
      end
    end
  end

  -- Pass 5: optionally destroy sessions left completely empty (0 windows)
  if cleanup_empty then
    for _, s in ipairs(plan.sessions) do
      if not claimed_sessions[s.session_id] then
        local view = rex.call("session.view", { session_id = s.session_id })
        if view and #(view.windows or {}) == 0 then
          local _, err = rex.call("session.destroy", { session_id = s.session_id })
          if not err then
            stats.destroyed = stats.destroyed + 1
          end
        end
      end
    end
  end

  -- Pass 6: reorder managed sessions in sidebar
  local ordered_sids = {}
  for _, name in ipairs(plan.group_order) do
    local sid = target_session_for_group[name]
    if sid then
      table.insert(ordered_sids, sid)
    end
  end
  for i = #ordered_sids - 1, 1, -1 do
    rex.call("session.move", {
      session_id = ordered_sids[i],
      before_session_id = ordered_sids[i + 1],
    })
  end

  -- Pass 7: restore focus & optionally collapse other sessions
  local focus_sid = plan.active_in_ignored and plan.current_session_id or active_target_session_id or ordered_sids[1]
  if focus_sid and rex.client and rex.client.queue then
    pcall(function()
      rex.client.queue("session.select", {
        session_id = focus_sid,
        window_id = plan.active_window_id,
      })
      if collapse_others then
        rex.client.queue("session.collapse_others", {
          session_id = focus_sid,
        })
      end
    end)
  end

  return stats
end

local function build_picker_items(preview, cfg, t)
  local default_mode = cfg.default_mode or "tidy_only"
  local tidy_only = {
    id = "tidy_only",
    title = t.opt_tidy_only_title,
    subtitle = (default_mode == "tidy_only") and preview or t.opt_tidy_only_sub,
    detail = (default_mode == "tidy_only") and t.badge_default or nil,
  }
  local tidy_collapse = {
    id = "tidy_and_collapse",
    title = t.opt_tidy_collapse_title,
    subtitle = (default_mode == "tidy_and_collapse") and preview or t.opt_tidy_collapse_sub,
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

function M.setup(opts)
  local cfg = opts or {}
  local t = resolve_locale(cfg.locale or "en")
  local key = (cfg.key == nil) and "shift+cmd+o" or cfg.key

  rex.action{
    name = "tidy_sidebar",
    title = t.action_title,
    description = t.action_desc,
    category = "Session",
    keywords = "tidy organize sidebar group sort workspace 整理 侧边栏 归类",
    args = {
      mode = "string?",
    },
    run = function(ctx, args)
      local current_sid = (ctx and ctx.session_id) or rex.session_id
      local plan, err = M._scan_workspace(current_sid, cfg)
      if not plan then
        if rex.log then
          rex.log("error", "tidy_sidebar: " .. tostring(err))
        end
        return { error = err }
      end

      local mode = args and args.mode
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
        }
      end

      if not mode or mode == "" then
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

      local collapse = (mode == "tidy_and_collapse")
      local stats = M._execute_tidy(plan, collapse, cfg)
      stats.mode = mode
      stats.preview = M._format_preview(plan, cfg)
      return stats
    end,
  }

  if key and key ~= "" and key ~= false then
    rex.bind(key, "tidy_sidebar")
  end
end

return M
