-- Unit tests for tidy_sidebar.lua (Lua 5.1 compatible)
-- Run locally with: lua5.1 tests/test_tidy_sidebar.lua
-- Or via Rex CLI:   rex do tests/test_tidy_sidebar.lua

package.path = "./?.lua;../?.lua;" .. package.path

local passed = 0
local failed = 0

local function assert_eq(actual, expected, msg)
  if actual ~= expected then
    failed = failed + 1
    error(string.format("FAIL [%s]: expected %s, got %s", msg or "assert_eq", tostring(expected), tostring(actual)), 2)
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

-- Mock `rex` global so tests never touch a real Rex server
local function make_mock_rex(initial_state)
  local state = {
    sessions = {},
    session_order = {},
    procs = initial_state.procs or {},
    pwds = initial_state.pwds or {},
    queued = {},
    next_id = 1,
    destroyed = {},
    transfers = {},
    renames = {},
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
        return {}
      elseif method == "session.move" then
        local idx = nil
        for i, sid in ipairs(state.session_order) do
          if sid == args.session_id then idx = i break end
        end
        if idx then
          table.remove(state.session_order, idx)
          if args.before_session_id then
            for i, sid in ipairs(state.session_order) do
              if sid == args.before_session_id then
                table.insert(state.session_order, i, args.session_id)
                return {}
              end
            end
          end
          table.insert(state.session_order, args.session_id)
        end
        return {}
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

local function make_win(wid, bid)
  return {
    window_id = wid,
    label = "Win " .. wid,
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

local tidy = require("tidy_sidebar")

test("group_name_from_cwd resolves git root, subfolders, home, and aliases", function()
  local fake_fs = {
    ["/Users/dev/code/app/.git/HEAD"] = true,
  }
  local cfg = {
    _file_exists = function(p) return fake_fs[p] == true end,
    aliases = { ["my-long-project-name"] = "short-name" },
  }

  assert_eq(tidy._group_name_from_cwd("/Users/dev/code/app/src/web", "/Users/dev", cfg), "app", "git subfolder")
  assert_eq(tidy._group_name_from_cwd("/Users/dev", "/Users/dev", cfg), "Home", "home dir")
  assert_eq(tidy._group_name_from_cwd("/Users/dev/my-long-project-name", "/Users/dev", cfg), "short-name", "alias")
  assert_eq(tidy._group_name_from_cwd("/tmp/scratch/", "/Users/dev", cfg), "scratch", "plain dir")
  assert_eq(tidy._group_name_from_cwd("/", "/Users/dev", cfg), "Root", "root dir")
end)

test("group_by = cwd disables git root walking", function()
  local fake_fs = { ["/Users/dev/code/app/.git/HEAD"] = true }
  local cfg = {
    group_by = "cwd",
    _file_exists = function(p) return fake_fs[p] == true end,
  }
  assert_eq(tidy._group_name_from_cwd("/Users/dev/code/app/frontend", "/Users/dev", cfg), "frontend", "cwd mode")
end)

test("organizes scattered tabs, reuses largest session, sorts by count, preserves focus", function()
  local mock, state = make_mock_rex({
    current_session_id = "s1",
    sessions = {
      {
        session_id = "s1",
        label = "brave-meadow",
        active_window_id = "w2",
        windows = {
          make_win("w1", "b1"),
          make_win("w2", "b2"),
          make_win("w3", "b3"),
        },
      },
    },
    procs = {
      b1 = { home = "/Users/dev", foreground = { cwd = "/Users/dev/proj-a" } },
      b2 = { home = "/Users/dev", foreground = { cwd = "/Users/dev/proj-b" } },
      b3 = { home = "/Users/dev", foreground = { cwd = "/Users/dev/proj-a" } },
    },
  })
  _G.rex = mock

  local cfg = { _file_exists = function() return false end }
  local plan = tidy._scan_workspace("s1", cfg)
  assert_eq(#plan.group_order, 2, "2 groups")
  assert_eq(plan.group_order[1], "proj-a", "proj-a first (2 tabs)")
  assert_eq(plan.group_order[2], "proj-b", "proj-b second (1 tab)")

  local stats = tidy._execute_tidy(plan, false, cfg)
  assert_eq(stats.renamed, 1, "reused s1 for proj-a")
  assert_eq(stats.created, 1, "created session for proj-b")
  assert_eq(stats.moved, 1, "moved only w2")
  assert_eq(stats.destroyed, 0, "no empty sessions destroyed")
  assert_eq(state.sessions["s1"].label, "proj-a", "s1 renamed to proj-a")
  assert_eq(#state.sessions["s1"].windows, 2, "proj-a has 2 windows")
  assert_eq(state.queued[1].action, "session.select", "focus restored")
  assert_eq(state.queued[1].args.window_id, "w2", "active window preserved")
  assert_eq(#state.queued, 1, "no collapse queued when collapse_others=false")
end)

test("ignores sessions listed in ignore_sessions", function()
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
        label = "temp",
        windows = { make_win("w2", "b2") },
      },
    },
    procs = {
      b1 = { home = "/Users/dev", foreground = { cwd = "/Users/dev/proj-x" } },
      b2 = { home = "/Users/dev", foreground = { cwd = "/Users/dev/proj-x" } },
    },
  })
  _G.rex = mock

  local cfg = {
    ignore_sessions = { "pinned" },
    _file_exists = function() return false end,
  }
  local plan = tidy._scan_workspace("s1", cfg)
  local stats = tidy._execute_tidy(plan, false, cfg)
  assert_eq(state.sessions["s1"].label, "pinned", "ignored session untouched")
  assert_eq(#state.sessions["s1"].windows, 1, "ignored session window untouched")
  assert_eq(state.sessions["s2"].label, "proj-x", "other session renamed")
  assert_eq(stats.moved, 0, "no windows moved")
end)

test("cleans up session left empty after all windows transfer out", function()
  local mock, state = make_mock_rex({
    current_session_id = "s1",
    sessions = {
      {
        session_id = "s1",
        label = "proj-a",
        windows = { make_win("w1", "b1") },
      },
      {
        session_id = "s2",
        label = "stray-session",
        windows = { make_win("w2", "b2") },
      },
    },
    procs = {
      b1 = { home = "/Users/dev", foreground = { cwd = "/Users/dev/proj-a" } },
      b2 = { home = "/Users/dev", foreground = { cwd = "/Users/dev/proj-a" } },
    },
  })
  _G.rex = mock

  local cfg = { _file_exists = function() return false end }
  local plan = tidy._scan_workspace("s1", cfg)
  local stats = tidy._execute_tidy(plan, true, cfg)
  assert_eq(stats.moved, 1, "moved w2 into proj-a")
  assert_eq(stats.destroyed, 1, "destroyed empty stray-session")
  assert_eq(state.sessions["s2"], nil, "s2 removed")
  assert_eq(#state.sessions["s1"].windows, 2, "proj-a now holds both windows")
  assert_eq(state.queued[2].action, "session.collapse_others", "collapse queued when requested")
end)

test("setup registers action with default_mode first and locale support", function()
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
    procs = {
      b1 = { home = "/Users/dev", foreground = { cwd = "/Users/dev/demo" } },
    },
  })
  _G.rex = mock

  tidy.setup({ locale = "zh", default_mode = "tidy_only", key = "shift+cmd+o" })
  assert_eq(state.registered_action.name, "tidy_sidebar", "action registered")
  assert_eq(state.registered_action.args.mode, "string?", "mode arg must be optional so zero-arg keybinding never warns")
  assert_eq(state.bound_key.key, "shift+cmd+o", "key bound")

  local res = state.registered_action.run({ session_id = "s1" }, {})
  assert_eq(res.cancelled, true, "esc cancels cleanly")
  assert_eq(state.last_pick.items[1].id, "tidy_only", "tidy_only is default first option")
  assert_eq(state.last_pick.items[1].detail, "默认", "zh locale applied")
end)

print(string.format("\nSummary: %d passed, %d failed", passed, failed))
if failed > 0 then
  os.exit(1)
end
