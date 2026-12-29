local names = require("autogroup.names")
local strings = require("autogroup.strings")

local M = {}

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

function M.rename_auto_sessions(cfg)
  return not cfg or cfg.rename_auto_sessions ~= false
end

function M.label_default_tabs(cfg)
  return cfg ~= nil and cfg.label_default_tabs == true
end

function M.build_actions(plan, cfg)
  cfg = cfg or {}
  local rename = M.rename_auto_sessions(cfg)
  local label_windows = M.label_default_tabs(cfg)
  local cleanup_empty = cfg.cleanup_empty ~= false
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
          if
            s
            and not claimed[sid]
            and names.is_auto_session_label(s.label)
            and count > best_count
          then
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
      if label_windows and names.is_default_window_label(w.label) and w.label ~= name then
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

function M.format_preview(plan, cfg)
  local t = strings.resolve(cfg and cfg.locale)
  local sep = (t == strings.zh) and "、" or ", "
  local parts = {}
  local max_show = 5
  for i, name in ipairs(plan.group_order) do
    if i <= max_show then
      table.insert(parts, string.format("%s(%d)", name, #plan.groups[name].windows))
    else
      local remain = (t == strings.zh) and #plan.group_order or (#plan.group_order - max_show)
      table.insert(parts, string.format(t.preview_more, remain))
      break
    end
  end

  local summary = string.format(t.preview_fmt, #plan.windows, table.concat(parts, sep))
  local actions = plan.actions or M.build_actions(plan, cfg)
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

return M
