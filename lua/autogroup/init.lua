-- ============================================================================
--  rex-autogroup
--  Keep Rex tabs grouped by project.
--  Forked from rex-tidy-sidebar by yuyongyan29-dev.
--
--  License: MIT
-- ============================================================================

-- Load with require("autogroup"). Modules are required by absolute name, so
-- the directory holding this one must be on package.path: Rex's config folder
-- for a manual install, or the module tree a plugin manager adds while it loads.
local strings = require("autogroup.strings")
local scan = require("autogroup.scan")
local plan_mod = require("autogroup.plan")
local apply = require("autogroup.apply")
local watch = require("autogroup.watch")
local names = require("autogroup.names")
local focus = require("autogroup.focus")

local M = {}

M._parse_pwd = names.parse_pwd
M._group_name_from_cwd = names.group_name_from_cwd
M._assign_group_names = names.assign_group_names
M._is_auto_session_label = names.is_auto_session_label
M._is_default_window_label = names.is_default_window_label
M._scan_workspace = scan.workspace
M._build_actions = plan_mod.build_actions
M._format_preview = plan_mod.format_preview
M._execute_rewrite = apply.rewrite
M._place = apply.place
M._remote_control_enabled = focus.remote_control_enabled

local function shortcut_mode(cfg)
  local mode = cfg and cfg.shortcut_mode
  if type(mode) ~= "string" or mode == "" then
    return nil
  end
  return mode
end

local function build_picker_items(preview, cfg, t)
  local mode = shortcut_mode(cfg)
  local short = preview:match("^[^\n]+") or preview
  local group = {
    id = "tidy_only",
    title = t.opt_group_title,
    subtitle = t.opt_group_sub,
    detail = (mode == "tidy_only") and t.badge_default or nil,
  }
  local group_collapse = {
    id = "tidy_and_collapse",
    title = t.opt_group_collapse_title,
    subtitle = t.opt_group_collapse_sub,
    detail = (mode == "tidy_and_collapse") and t.badge_default or nil,
  }
  local collapse_only = {
    id = "collapse_only",
    title = t.opt_collapse_only_title,
    subtitle = t.opt_collapse_only_sub,
  }

  -- The first item is the one Enter picks, so it carries the preview.
  local items = { group, group_collapse, collapse_only }
  if mode == "tidy_and_collapse" then
    items = { group_collapse, group, collapse_only }
  end
  items[1].subtitle = short
  return items
end

function M._run(cfg, ctx, args)
  cfg = cfg or {}
  args = args or {}
  local t = strings.resolve(cfg.locale)
  if rex.args == nil then
    watch.sync(cfg, false)
  end
  local current_sid = (ctx and ctx.session_id) or rex.session_id
  local focus_block_id = (ctx and ctx.block_id) or rex.block_id
  if not current_sid or not focus_block_id then
    local visible = focus.visible_target()
    if visible then
      current_sid = current_sid or visible.session_id
      focus_block_id = focus_block_id or visible.block_id
    end
  end
  local scanned, err = scan.workspace(current_sid, cfg, focus_block_id)
  if not scanned then
    if rex.log then
      rex.log("error", "autogroup: " .. tostring(err))
    end
    return { error = err }
  end
  scanned.actions = plan_mod.build_actions(scanned, cfg)

  local mode = args.mode
  if mode == "preview" then
    local summary = {}
    for _, name in ipairs(scanned.group_order) do
      table.insert(summary, {
        group = name,
        count = #scanned.groups[name].windows,
      })
    end
    return {
      preview = plan_mod.format_preview(scanned, cfg),
      groups = summary,
      actions = scanned.actions,
    }
  end

  if not mode or mode == "" then
    mode = shortcut_mode(cfg)
  end

  if not mode then
    local preview = plan_mod.format_preview(scanned, cfg)
    local choice = rex.ui.pick({
      title = t.pick_title,
      placeholder = t.pick_placeholder,
      items = build_picker_items(preview, cfg, t),
    })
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

  -- The shortcut is the full rewrite. Auto Group itself only places the tab
  -- that changed.
  local stats = apply.rewrite(scanned, mode == "tidy_and_collapse", cfg)
  stats.mode = mode
  stats.preview = plan_mod.format_preview(scanned, cfg)
  return stats
end

function M.setup(opts)
  local cfg = opts or {}
  local t = strings.resolve(cfg.locale)
  local key = (cfg.key == nil) and "shift+cmd+o" or cfg.key

  rex.action({
    name = "autogroup",
    title = t.action_title,
    description = t.action_desc,
    category = "Session",
    keywords = "group organize sidebar project workspace 整理 侧边栏 归类",
    args = {
      mode = "string?",
    },
    run = function(ctx, args)
      return M._run(cfg, ctx, args)
    end,
  })

  if key and key ~= "" and key ~= false then
    rex.bind(key, "autogroup")
  end

  if rex.args == nil and not watch.is_config_check() then
    watch.sync(cfg, true)
  end
end

return M
