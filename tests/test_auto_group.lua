-- Unit tests for rex-auto-group.
-- Run with: lua tests/test_auto_group.lua
-- Or:       rex do tests/test_auto_group.lua

local root = "."
local info = debug.getinfo(1, "S")
if info and info.source and info.source:sub(1, 1) == "@" then
  local path = info.source:sub(2)
  root = path:match("^(.*)/tests/[^/]+$") or path:match("^(.*)/[^/]+$") or "."
end
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path

local passed = 0
local failed = 0

local function assert_eq(actual, expected, msg)
  if actual ~= expected then
    error(string.format("%s: expected %s, got %s", msg or "assert_eq", tostring(expected), tostring(actual)), 2)
  end
end

local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    passed = passed + 1
    print("PASS: " .. name)
  else
    failed = failed + 1
    print("FAIL: " .. name .. " -> " .. tostring(err))
  end
end

local function make_win(wid, bid, label)
  return {
    window_id = wid,
    label = label or ("Window " .. wid:gsub("%W", "")),
    focused_block_id = bid,
    layers = {
      {
        blocks = {
          { block_id = bid, creator_name = "com.superlogical.terminal" },
        },
      },
    },
  }
end

local function make_mock_rex(initial_state)
  local state = {
    sessions = {},
    session_order = {},
    procs = initial_state.procs or {},
    pwds = initial_state.pwds or {},
    queued = {},
    ops = {},
    next_id = 1,
    destroyed = {},
    transfers = {},
    renames = {},
    labels = {},
    attached_all = false,
  }

  for _, s in ipairs(initial_state.sessions or {}) do
    local copy_wins = {}
    for _, w in ipairs(s.windows or {}) do
      table.insert(copy_wins, w)
    end
    state.sessions[s.session_id] = {
      session_id = s.session_id,
      label = s.label,
      active_window_id = s.active_window_id,
      windows = copy_wins,
    }
    table.insert(state.session_order, s.session_id)
  end

  local mock = {
    session_id = initial_state.current_session_id,
    client = {
      queue = function(action, args)
        table.insert(state.queued, { action = action, args = args })
        table.insert(state.ops, action)
      end,
    },
    log = function() end,
    action = function(def) state.registered_action = def end,
    bind = function(k, a) state.bound_key = { key = k, action = a } end,
    ui = {
      pick = function(opts)
        state.last_pick = opts
        return initial_state.pick_result
      end,
    },
    call = function(method, args)
      args = args or {}
      if method == "session.attach_all" then
        state.attached_all = true
        return { sessions = {} }
      elseif method == "session.list" then
        local out = {}
        for _, sid in ipairs(state.session_order) do
          local s = state.sessions[sid]
          if s then
            table.insert(out, { session_id = s.session_id, label = s.label })
          end
        end
        return { sessions = out }
      elseif method == "session.view" then
        if not state.attached_all and args.session_id ~= initial_state.current_session_id then
          return nil, "stream is not attached to session " .. tostring(args.session_id)
        end
        local s = state.sessions[args.session_id]
        if not s then return nil, "session_not_found" end
        return {
          session_id = s.session_id,
          label = s.label,
          active_window_id = s.active_window_id,
          windows = s.windows,
        }
      elseif method == "session.create" then
        local sid = "session:new-" .. tostring(state.next_id)
        state.next_id = state.next_id + 1
        state.sessions[sid] = {
          session_id = sid,
          label = args.label or "auto",
          windows = {},
        }
        table.insert(state.session_order, sid)
        return { session_id = sid }
      elseif method == "session.set_label" then
        local s = state.sessions[args.session_id]
        s.label = args.label
        table.insert(state.renames, { session_id = args.session_id, label = args.label })
        return {}
      elseif method == "session.set_window_label" then
        for _, s in pairs(state.sessions) do
          for _, w in ipairs(s.windows) do
            if w.window_id == args.window_id then
              w.label = args.label
            end
          end
        end
        table.insert(state.labels, args)
        return {}
      elseif method == "session.transfer_window" then
        local src = state.sessions[args.session_id]
        local dst = state.sessions[args.to_session_id]
        local moved = nil
        for i, w in ipairs(src.windows) do
          if w.window_id == args.window_id then
            moved = table.remove(src.windows, i)
            break
          end
        end
        assert(moved, "window not found in source session")
        table.insert(dst.windows, moved)
        if args.focus then
          dst.active_window_id = moved.window_id
        end
        table.insert(state.transfers, { from = args.session_id, to = args.to_session_id, window_id = args.window_id })
        return { revision = 1, to_revision = 1 }
      elseif method == "session.destroy" then
        local s = state.sessions[args.session_id]
        assert(#s.windows == 0, "SAFETY VIOLATION: attempted to destroy non-empty session!")
        state.sessions[args.session_id] = nil
        for i, sid in ipairs(state.session_order) do
          if sid == args.session_id then
            table.remove(state.session_order, i)
            break
          end
        end
        table.insert(state.destroyed, args.session_id)
        table.insert(state.ops, "session.destroy")
        return {}
      elseif method == "session.focus_window" then
        local s = state.sessions[args.session_id]
        if s then s.active_window_id = args.window_id end
        return {}
      elseif method == "session.move" then
        error("group order must stay stable")
      elseif method == "client.list" then
        return { clients = {} }
      elseif method == "block.method" then
        if args.method == "process" then
          return state.procs[args.block_id]
        elseif args.method == "pwd" then
          return state.pwds[args.block_id]
        end
      end
      return nil, "unknown method: " .. tostring(method)
    end,
  }

  return mock, state
end

local plugin = require("auto_group")

test("pwd parsing accepts plain paths and file URLs", function()
  assert_eq(plugin._parse_pwd("file://area51.local/Users/nani/.config/rex"), "/Users/nani/.config/rex", "file host")
  assert_eq(plugin._parse_pwd("file:///Volumes/BLACK/Projects/bbtel"), "/Volumes/BLACK/Projects/bbtel", "file triple")
  assert_eq(plugin._parse_pwd("/Users/nani"), "/Users/nani", "plain")
end)

test("group names follow git root, home, aliases, and collisions", function()
  local fake_fs = {
    ["/Users/dev/code/app/.git/HEAD"] = true,
  }
  local cfg = {
    _file_exists = function(p) return fake_fs[p] == true end,
    aliases = { ["my-long-project-name"] = "short-name" },
  }
  assert_eq(plugin._group_name_from_cwd("/Users/dev/code/app/src/web", "/Users/dev", cfg), "app", "git subfolder")
  assert_eq(plugin._group_name_from_cwd("/Users/dev", "/Users/dev", cfg), "Home", "home dir")
  assert_eq(plugin._group_name_from_cwd("/Users/dev/my-long-project-name", "/Users/dev", cfg), "short-name", "alias")
  assert_eq(plugin._group_name_from_cwd("file://host/tmp/scratch/", "/Users/dev", cfg), "scratch", "file url")

  local assigned = plugin._assign_group_names({
    { target_dir = "/a/app", base = "app" },
    { target_dir = "/b/app", base = "app" },
    { target_dir = "/c/rex", base = "rex" },
  })
  assert_eq(assigned[1], "a/app", "collision 1")
  assert_eq(assigned[2], "b/app", "collision 2")
  assert_eq(assigned[3], "rex", "unique")
end)

test("only Rex default session names are treated as automatic", function()
  assert_eq(plugin._is_auto_session_label("quiet-meadow"), true, "rex default")
  assert_eq(plugin._is_auto_session_label("dawn-hollow"), true, "sampled default")
  assert_eq(plugin._is_auto_session_label("my-app"), false, "user label")
  assert_eq(plugin._is_auto_session_label("bbtel"), false, "project label")
  assert_eq(plugin._is_default_window_label("Window 42ad5b05"), true, "default window")
  assert_eq(plugin._is_default_window_label("editor"), false, "named window")
end)

test("full rewrite groups tabs, keeps order, and leaves user session names", function()
  local mock, state = make_mock_rex({
    current_session_id = "s1",
    sessions = {
      {
        session_id = "s1",
        label = "quiet-meadow",
        active_window_id = "w2",
        windows = {
          make_win("w1", "b1", "Window a1"),
          make_win("w2", "b2", "Window b2"),
          make_win("w3", "b3", "editor"),
        },
      },
      {
        session_id = "s2",
        label = "notes",
        windows = {
          make_win("w4", "b4", "Window c4"),
        },
      },
    },
    pwds = {
      b1 = { pwd = "file://host/Users/dev/proj-a" },
      b2 = { pwd = "/Users/dev/proj-b" },
      b3 = { pwd = "/Users/dev/proj-a" },
      b4 = { pwd = "/Users/dev/proj-b" },
    },
    procs = {
      b1 = { home = "/Users/dev" },
      b2 = { home = "/Users/dev" },
      b3 = { home = "/Users/dev" },
      b4 = { home = "/Users/dev" },
    },
  })
  _G.rex = mock

  local cfg = { _file_exists = function() return false end }
  local scanned = plugin._scan_workspace("s1", cfg)
  assert_eq(scanned.group_order[1], "proj-a", "first seen group stays first")
  assert_eq(scanned.group_order[2], "proj-b", "second group stays second")

  local stats = plugin._execute_rewrite(scanned, false, cfg)
  assert_eq(state.sessions["s1"].label, "proj-a", "auto session renamed")
  assert_eq(state.sessions["s2"], nil, "emptied user session was cleaned up, not renamed")
  assert_eq(stats.created, 1, "created proj-b")
  assert_eq(#state.sessions["s1"].windows, 2, "proj-a has two tabs")
  local kept_user_name = false
  for _, sid in ipairs(state.session_order) do
    if state.sessions[sid] and state.sessions[sid].label == "notes" then
      kept_user_name = true
    end
  end
  assert_eq(kept_user_name, false, "user name was not reused as a project group")
  assert_eq(state.queued[1].action, "session.select", "focus restored")
  assert_eq(state.queued[1].args.window_id, "w2", "active window preserved")
  local select_at, destroy_at = nil, nil
  for i, op in ipairs(state.ops) do
    if op == "session.select" and not select_at then select_at = i end
    if op == "session.destroy" and not destroy_at then destroy_at = i end
  end
  assert_eq(select_at ~= nil and destroy_at ~= nil and select_at < destroy_at, true, "restored focus before destroying an empty session")
end)

test("ignored sessions stay untouched", function()
  local mock, state = make_mock_rex({
    current_session_id = "s1",
    sessions = {
      {
        session_id = "s1",
        label = "pinned",
        active_window_id = "w1",
        windows = { make_win("w1", "b1") },
      },
      {
        session_id = "s2",
        label = "quiet-cliff",
        windows = { make_win("w2", "b2") },
      },
    },
    pwds = {
      b1 = { pwd = "/Users/dev/proj-x" },
      b2 = { pwd = "/Users/dev/proj-x" },
    },
    procs = {
      b1 = { home = "/Users/dev" },
      b2 = { home = "/Users/dev" },
    },
  })
  _G.rex = mock

  local cfg = {
    ignore_sessions = { "pinned" },
    _file_exists = function() return false end,
  }
  local scanned = plugin._scan_workspace("s1", cfg)
  plugin._execute_rewrite(scanned, false, cfg)
  assert_eq(state.sessions["s1"].label, "pinned", "ignored session untouched")
  assert_eq(#state.sessions["s1"].windows, 1, "ignored window untouched")
  assert_eq(state.sessions["s2"].label, "proj-x", "auto session renamed")
end)

test("setup opens the picker when shortcut_mode is unset", function()
  local mock, state = make_mock_rex({
    current_session_id = "s1",
    pick_result = nil,
    sessions = {
      {
        session_id = "s1",
        label = "misc",
        windows = { make_win("w1", "b1") },
      },
    },
    pwds = { b1 = { pwd = "/Users/dev/demo" } },
    procs = { b1 = { home = "/Users/dev" } },
  })
  _G.rex = mock

  plugin.setup({ locale = "zh", key = "shift+cmd+o" })
  assert_eq(state.registered_action.name, "auto_group", "action registered")
  assert_eq(state.registered_action.args.mode, "string?", "mode stays optional")
  assert_eq(state.bound_key.action, "auto_group", "shortcut bound to auto_group")

  local res = state.registered_action.run({ session_id = "s1" }, {})
  assert_eq(res.cancelled, true, "esc cancels")
  assert_eq(state.last_pick.items[1].id, "tidy_only", "group action is first")
  assert_eq(state.last_pick.items[1].detail, nil, "no default badge when shortcut_mode is nil")
end)

test("live grouping keeps the moved tab selected", function()
  local mock, state = make_mock_rex({
    current_session_id = "s1",
    sessions = {
      {
        session_id = "s1",
        label = "proj-a",
        active_window_id = "w1",
        windows = { make_win("w1", "b1", "proj-a") },
      },
      {
        session_id = "s2",
        label = "other",
        active_window_id = "w2",
        windows = { make_win("w2", "b2", "Window b2") },
      },
    },
    pwds = {
      b1 = { pwd = "/Users/dev/proj-a" },
      b2 = { pwd = "/Users/dev/proj-a" },
    },
    procs = {
      b1 = { home = "/Users/dev" },
      b2 = { home = "/Users/dev" },
    },
  })
  mock.exec = function()
    return { ok = true, stdout = "other - other" }
  end
  _G.rex = mock

  local stats = plugin._place({
    _file_exists = function() return false end,
  }, {
    session_id = "s2",
    block_id = "b2",
  }, {})
  assert_eq(stats.moved, 1, "moved the changed tab")
  assert_eq(#state.sessions["s1"].windows, 2, "tab joined proj-a")
  assert_eq(state.sessions["s2"], nil, "emptied source session was destroyed")
  assert_eq(state.queued[1].action, "session.select", "app followed the moved tab")
  assert_eq(state.queued[1].args.window_id, "w2", "selected the tab that changed")
  assert_eq(state.transfers[1].window_id, "w2", "moved the tab that changed")
  local select_at, destroy_at = nil, nil
  for i, op in ipairs(state.ops) do
    if op == "session.select" and not select_at then select_at = i end
    if op == "session.destroy" and not destroy_at then destroy_at = i end
  end
  assert_eq(select_at ~= nil and destroy_at ~= nil and select_at < destroy_at, true, "selected the moved tab before destroying the empty session")
end)

test("shortcut_mode runs without asking", function()
  local mock, state = make_mock_rex({
    current_session_id = "s1",
    sessions = {
      {
        session_id = "s1",
        label = "quiet-meadow",
        active_window_id = "w1",
        windows = { make_win("w1", "b1") },
      },
    },
    pwds = { b1 = { pwd = "/Users/dev/demo" } },
    procs = { b1 = { home = "/Users/dev" } },
  })
  _G.rex = mock

  plugin.setup({ shortcut_mode = "tidy_only", key = false })
  local res = state.registered_action.run({ session_id = "s1" }, {})
  assert_eq(res.mode, "tidy_only", "ran immediately")
  assert_eq(state.last_pick, nil, "picker stayed closed")
  assert_eq(state.sessions["s1"].label, "demo", "rewrite renamed the auto session")
end)

print(string.format("\nSummary: %d passed, %d failed", passed, failed))
if failed > 0 then
  os.exit(1)
end
