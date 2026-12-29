local names = require("autogroup.names")
local plan_mod = require("autogroup.plan")
local scan = require("autogroup.scan")
local focus = require("autogroup.focus")
local strings = require("autogroup.strings")

local M = {}

local function log(level, message)
  if rex.log then
    rex.log(level, "autogroup: " .. message)
  end
end

local function session_empty(session_id)
  local view = rex.call("session.view", { session_id = session_id })
  return view ~= nil and #(view.windows or {}) == 0
end

-- session.destroy closes every tab in the session. Check twice so a tab that
-- arrived after the first view is not killed with the empty session.
local function destroy_empty_session(session_id)
  if not session_empty(session_id) then
    return false
  end
  if not session_empty(session_id) then
    return false
  end
  local _, err = rex.call("session.destroy", { session_id = session_id })
  return not err
end

function M.rewrite(plan, collapse_others, cfg)
  cfg = cfg or {}
  local actions = plan.actions or plan_mod.build_actions(plan, cfg)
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
    else
      log("warn", "failed to create session " .. item.label .. ": " .. tostring(err))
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
      else
        log("warn", "failed to transfer window " .. item.window_id .. ": " .. tostring(err))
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

  -- Select the shown tab before destroying an emptied session. Destroying
  -- the session Rex.app is still showing flashes an empty pane, then the
  -- app lands on another tab.
  local restored, restore_err = pcall(focus.restore, plan, collapse_others)
  if not restored then
    log("warn", "could not restore the selected tab: " .. tostring(restore_err))
  end

  for _, item in ipairs(actions.destroys) do
    if destroy_empty_session(item.session_id) then
      stats.destroyed = stats.destroyed + 1
    end
  end

  return stats
end

local function find_window_for_block(plan, session_id, block_id, window_id)
  for _, win in ipairs(plan.windows) do
    if window_id and win.window_id == window_id then
      return win
    end
  end
  if not block_id then
    return nil
  end
  local view = rex.call("session.view", { session_id = session_id })
  for _, win in ipairs((view and view.windows) or {}) do
    if scan.window_contains_block(win, block_id) then
      for _, item in ipairs(plan.windows) do
        if item.window_id == win.window_id then
          return item
        end
      end
    end
  end
  return nil
end

local function session_windows(plan, session_id)
  local windows = {}
  for _, win in ipairs(plan.windows) do
    if win.session_id == session_id then
      table.insert(windows, win)
    end
  end
  return windows
end

local function session_matches_group(plan, session_id, group)
  local windows = session_windows(plan, session_id)
  if #windows == 0 then
    return false
  end
  for _, win in ipairs(windows) do
    if win.skip or win.group ~= group then
      return false
    end
  end
  return true
end

local function session_labeled(plan, label)
  local fallback = nil
  for _, s in ipairs(plan.sessions) do
    if s.label == label then
      if s.window_count == 0 or session_matches_group(plan, s.session_id, label) then
        return s.session_id
      end
      fallback = fallback or s.session_id
    end
  end
  return fallback
end

local function destroy_if_empty(session_id, cfg, stats)
  if cfg.cleanup_empty == false then
    return
  end
  if destroy_empty_session(session_id) then
    stats.destroyed = stats.destroyed + 1
  end
end

local function maybe_label_window(cfg, win, session_id, group, stats)
  if not plan_mod.label_default_tabs(cfg) then
    return
  end
  if names.is_default_window_label(win.label) and win.label ~= group then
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

-- Incremental placement for one tab. The shortcut is the only path that
-- rewrites every group.
function M.place(cfg, ctx, ev)
  cfg = cfg or {}
  ctx = ctx or {}
  ev = ev or {}
  local scanned, err = scan.workspace(ctx.session_id or rex.session_id, cfg, ctx.block_id)
  if not scanned then
    log("error", tostring(err))
    return { error = err }
  end

  if scanned.active_in_ignored then
    return { skipped = "ignored" }
  end

  local win = find_window_for_block(scanned, ctx.session_id, ctx.block_id, ev.window_id)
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
    block_id = ctx.block_id,
    group = win.group,
  }

  -- Rex does not report which tab is on screen. The tab that changed
  -- directory is the one being used, so the app follows that tab after
  -- the move. Otherwise Rex.app stays on another tab in the old session.
  local target_sid = session_labeled(scanned, win.group)

  if not target_sid and plan_mod.rename_auto_sessions(cfg) then
    local current = nil
    for _, s in ipairs(scanned.sessions) do
      if s.session_id == win.session_id then
        current = s
        break
      end
    end
    if
      current
      and names.is_auto_session_label(current.label)
      and session_matches_group(scanned, win.session_id, win.group)
    then
      local _, rename_err = rex.call("session.set_label", {
        session_id = win.session_id,
        label = win.group,
      })
      if not rename_err then
        stats.renamed = 1
        target_sid = win.session_id
        win.session_label = win.group
      end
    end
  end

  if not target_sid then
    local created, create_err = rex.call("session.create", { label = win.group })
    if not created or not created.session_id then
      return { error = create_err or "create failed" }
    end
    target_sid = created.session_id
    stats.created = 1
  end

  local from_sid = win.session_id
  if win.session_id ~= target_sid then
    local _, move_err = rex.call("session.transfer_window", {
      session_id = win.session_id,
      window_id = win.window_id,
      to_session_id = target_sid,
      focus = true,
    })
    if move_err then
      if stats.created == 1 then
        destroy_empty_session(target_sid)
      end
      return { error = move_err }
    end
    stats.moved = 1
    win.session_id = target_sid
  end

  if stats.moved == 1 then
    -- Follow the tab before the old session is destroyed. Otherwise the
    -- app is left showing that session after its last tab has left.
    rex.call("session.focus_window", {
      session_id = target_sid,
      window_id = win.window_id,
    })
    focus.select_on_app(target_sid, win.window_id, cfg.auto_collapse == true)
    focus.wait_until_showing(target_sid, win.window_id)
    destroy_if_empty(from_sid, cfg, stats)
  end

  maybe_label_window(cfg, win, target_sid, win.group, stats)
  return stats
end

function M.cleanup_empty(cfg, ctx)
  cfg = cfg or {}
  if cfg.cleanup_empty == false then
    return { destroyed = 0 }
  end
  local t = strings.resolve(cfg.locale)
  local attached, attach_err = scan.attach_all(t)
  if not attached then
    return { error = attach_err }
  end
  local sid = (ctx and ctx.session_id) or rex.session_id
  local view = rex.call("session.view", { session_id = sid })
  if view and #(view.windows or {}) == 0 then
    local ignore = {}
    for _, label in ipairs(cfg.ignore_sessions or {}) do
      ignore[label] = true
    end
    if not ignore[view.label or ""] and destroy_empty_session(sid) then
      return { destroyed = 1 }
    end
  end
  return { destroyed = 0 }
end

return M
