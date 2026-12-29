-- Unit tests for rex-autogroup.
-- Run with: lua tests/test_autogroup.lua
-- Or:       rex do tests/test_autogroup.lua

-- Keep setup() from stopping the live watcher while these tests run.
AUTOGROUP_TEST = true

local root = "."
local info = debug.getinfo(1, "S")
if info and info.source and not info.source:find("\n", 1, true) then
  -- Plain Lua reports "@path"; Rex reports the bare path.
  local path = (info.source:gsub("^@", ""))
  root = path:match("^(.*)/tests/[^/]+$")
    or (path:match("^tests/") and ".")
    or path:match("^(.*)/[^/]+$")
    or "."
end
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local passed = 0
local failed = 0

local function assert_eq(actual, expected, msg)
  if actual ~= expected then
    error(
      string.format(
        "%s: expected %s, got %s",
        msg or "assert_eq",
        tostring(expected),
        tostring(actual)
      ),
      2
    )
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

local function make_win(wid, bid, label, owner)
  return {
    window_id = wid,
    label = label or ("Window " .. wid:gsub("%W", "")),
    focused_block_id = bid,
    layers = {
      {
        blocks = {
          { block_id = bid, creator_name = "com.superlogical.terminal", owner = owner },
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
    attach_scope = nil,
    fail_transfer = false,
    clients = initial_state.clients or {},
    refused_clients = initial_state.refused_clients or {},
    performed = {},
    window_title = initial_state.window_title,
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
    sleep = function() end,
    exec = setmetatable({
      session = function()
        return nil, "no session exec in tests"
      end,
    }, {
      __call = function(_, cmd)
        if cmd and cmd[1] == "osascript" then
          return { ok = true, code = 0, stdout = (state.window_title or "") .. "\n", stderr = "" }
        end
        return { ok = true, code = 0, stdout = "", stderr = "" }
      end,
    }),
    action = function(def)
      state.registered_action = def
    end,
    bind = function(k, a)
      state.bound_key = { key = k, action = a }
    end,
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
        state.attach_scope = args.event_scope
        return { sessions = {} }
      elseif method == "session.list" then
        local out = {}
        for _, sid in ipairs(state.session_order) do
          local s = state.sessions[sid]
          if s then
            table.insert(out, { session_id = s.session_id, label = s.label })
          end
        end
        if initial_state.ghost_session then
          table.insert(out, initial_state.ghost_session)
        end
        return { sessions = out }
      elseif method == "session.view" then
        if initial_state.on_view then
          initial_state.on_view(state, args)
        end
        if not state.attached_all and args.session_id ~= initial_state.current_session_id then
          return nil, "stream is not attached to session " .. tostring(args.session_id)
        end
        local s = state.sessions[args.session_id]
        if not s then
          return nil, "session_not_found"
        end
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
        if state.fail_transfer or initial_state.fail_transfer then
          return nil, "conflict"
        end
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
        table.insert(
          state.transfers,
          { from = args.session_id, to = args.to_session_id, window_id = args.window_id }
        )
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
        if s then
          s.active_window_id = args.window_id
        end
        return {}
      elseif method == "session.move" then
        error("group order must stay stable")
      elseif method == "client.list" then
        return { clients = state.clients }
      elseif method == "client.perform" then
        if state.refused_clients[args.client_id] then
          return nil,
            "Rex.app is not accepting actions. Turn on Remote Control in its Settings under General. (status=403 code=refused)"
        end
        table.insert(state.performed, {
          client_id = args.client_id,
          action = args.action,
          args = args.args,
        })
        table.insert(state.ops, args.action)
        if args.action == "session.select" and args.args then
          -- Rex.app keeps a claim on tabs it has already shown.
          for _, s in pairs(state.sessions) do
            for _, w in ipairs(s.windows or {}) do
              if
                s.session_id == args.args.session_id
                and (not args.args.window_id or w.window_id == args.args.window_id)
              then
                for _, layer in ipairs(w.layers or {}) do
                  for _, block in ipairs(layer.blocks or {}) do
                    block.owner = args.client_id
                  end
                end
                state.window_title = (w.label or "") .. " - " .. (s.label or "")
              end
            end
          end
        end
        return { performed_by = args.client_id }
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

local plugin = require("autogroup")

test("pwd parsing accepts plain paths and file URLs", function()
  assert_eq(
    plugin._parse_pwd("file://area51.local/Users/nani/.config/rex"),
    "/Users/nani/.config/rex",
    "file host"
  )
  assert_eq(
    plugin._parse_pwd("file:///Volumes/BLACK/Projects/bbtel"),
    "/Volumes/BLACK/Projects/bbtel",
    "file triple"
  )
  assert_eq(plugin._parse_pwd("/Users/nani"), "/Users/nani", "plain")
end)

test("group names follow git root, home, aliases, and collisions", function()
  local fake_fs = {
    ["/Users/dev/code/app/.git/HEAD"] = true,
  }
  local cfg = {
    _file_exists = function(p)
      return fake_fs[p] == true
    end,
    aliases = { ["my-long-project-name"] = "short-name" },
  }
  assert_eq(
    plugin._group_name_from_cwd("/Users/dev/code/app/src/web", "/Users/dev", cfg),
    "app",
    "git subfolder"
  )
  assert_eq(plugin._group_name_from_cwd("/Users/dev", "/Users/dev", cfg), "Home", "home dir")
  assert_eq(
    plugin._group_name_from_cwd("/Users/dev/my-long-project-name", "/Users/dev", cfg),
    "short-name",
    "alias"
  )
  assert_eq(
    plugin._group_name_from_cwd("file://host/tmp/scratch/", "/Users/dev", cfg),
    "scratch",
    "file url"
  )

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

  local cfg = {
    _file_exists = function()
      return false
    end,
  }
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
    if op == "session.select" and not select_at then
      select_at = i
    end
    if op == "session.destroy" and not destroy_at then
      destroy_at = i
    end
  end
  assert_eq(
    select_at ~= nil and destroy_at ~= nil and select_at < destroy_at,
    true,
    "restored focus before destroying an empty session"
  )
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
    _file_exists = function()
      return false
    end,
  }
  local scanned = plugin._scan_workspace("s1", cfg)
  plugin._execute_rewrite(scanned, false, cfg)
  assert_eq(state.sessions["s1"].label, "pinned", "ignored session untouched")
  assert_eq(#state.sessions["s1"].windows, 1, "ignored window untouched")
  assert_eq(state.sessions["s2"].label, "proj-x", "auto session renamed")
end)

test("default tab names are only relabeled when label_default_tabs is on", function()
  local function run(extra)
    local mock, state = make_mock_rex({
      current_session_id = "s1",
      sessions = {
        {
          session_id = "s1",
          label = "quiet-cliff",
          active_window_id = "w1",
          windows = { make_win("w1", "b1", "Window b1") },
        },
      },
      pwds = { b1 = { pwd = "/Users/dev/proj-x" } },
      procs = { b1 = { home = "/Users/dev" } },
    })
    _G.rex = mock
    local cfg = {
      _file_exists = function()
        return false
      end,
    }
    for k, v in pairs(extra or {}) do
      cfg[k] = v
    end
    local scanned = plugin._scan_workspace("s1", cfg)
    return plugin._execute_rewrite(scanned, false, cfg), state
  end

  local stats = run()
  assert_eq(stats.labeled, 0, "default tab name stays by default")
  stats = run({ label_default_tabs = true })
  assert_eq(stats.labeled, 1, "opt-in relabels the default tab name")
end)

test("live grouping is on unless autogroup = false", function()
  local watch = require("autogroup.watch")
  assert_eq(watch.enabled({}), true, "empty config enables the watcher")
  assert_eq(watch.enabled({ autogroup = true }), true, "explicit true")
  assert_eq(watch.enabled({ autogroup = false }), false, "explicit false opts out")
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
  assert_eq(state.registered_action.name, "autogroup", "action registered")
  assert_eq(state.registered_action.args.mode, "string?", "mode stays optional")
  assert_eq(state.bound_key.action, "autogroup", "shortcut bound to autogroup")

  local res = state.registered_action.run({ session_id = "s1" }, {})
  assert_eq(res.cancelled, true, "esc cancels")
  assert_eq(state.last_pick.items[1].id, "tidy_only", "group action is first")
  assert_eq(state.last_pick.items[1].detail, nil, "no default badge when shortcut_mode is nil")
  assert_eq(
    state.last_pick.items[1].subtitle:find("demo(1)", 1, true) ~= nil,
    true,
    "first item previews the groups"
  )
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
    _file_exists = function()
      return false
    end,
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
    if op == "session.select" and not select_at then
      select_at = i
    end
    if op == "session.destroy" and not destroy_at then
      destroy_at = i
    end
  end
  assert_eq(
    select_at ~= nil and destroy_at ~= nil and select_at < destroy_at,
    true,
    "selected the moved tab before destroying the empty session"
  )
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

test("scan keeps block events attached", function()
  local mock, state = make_mock_rex({
    current_session_id = "s1",
    sessions = {
      {
        session_id = "s1",
        label = "demo",
        windows = { make_win("w1", "b1") },
      },
    },
    pwds = { b1 = { pwd = "/Users/dev/demo" } },
    procs = { b1 = { home = "/Users/dev" } },
  })
  _G.rex = mock
  plugin._scan_workspace("s1", {
    _file_exists = function()
      return false
    end,
  })
  assert_eq(state.attach_scope, "all", "scan must not drop terminal.pwd_changed")
end)

test("a session that disappears during scan is skipped", function()
  local mock, state = make_mock_rex({
    current_session_id = "s1",
    ghost_session = { session_id = "gone", label = "gone" },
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
  local scanned = plugin._scan_workspace("s1", {
    _file_exists = function()
      return false
    end,
  })
  assert_eq(scanned ~= nil, true, "scan survived a missing session")
  assert_eq(#scanned.windows, 1, "kept the live tab")
  plugin._execute_rewrite(scanned, false, {
    _file_exists = function()
      return false
    end,
  })
  assert_eq(state.sessions["s1"].label, "demo", "rewrite still grouped the live tab")
end)

test("empty-session cleanup refuses to destroy a session that gained a tab", function()
  local seen = 0
  local mock, state = make_mock_rex({
    current_session_id = "s1",
    sessions = {
      {
        session_id = "s1",
        label = "proj-a",
        windows = {},
      },
    },
    on_view = function(st, args)
      if args.session_id ~= "s1" then
        return
      end
      seen = seen + 1
      if seen == 2 then
        st.sessions["s1"].windows = { make_win("w1", "b1") }
      end
    end,
  })
  _G.rex = mock
  local apply = require("autogroup.apply")
  local result = apply.cleanup_empty({}, { session_id = "s1" })
  assert_eq(result.destroyed, 0, "did not destroy a session that was no longer empty")
  assert_eq(state.sessions["s1"] ~= nil, true, "session kept")
  assert_eq(#state.sessions["s1"].windows, 1, "new tab kept")
end)

test("live grouping rolls back a session created for a failed move", function()
  local mock, state = make_mock_rex({
    current_session_id = "s1",
    fail_transfer = true,
    sessions = {
      {
        session_id = "s1",
        label = "other",
        windows = { make_win("w1", "b1", "Window b1") },
      },
    },
    pwds = { b1 = { pwd = "/Users/dev/proj-a" } },
    procs = { b1 = { home = "/Users/dev" } },
  })
  _G.rex = mock
  local stats = plugin._place({
    _file_exists = function()
      return false
    end,
  }, {
    session_id = "s1",
    block_id = "b1",
  }, {})
  assert_eq(stats.error, "conflict", "reported the failed move")
  local leftover = 0
  for _, sid in ipairs(state.session_order) do
    if state.sessions[sid] and state.sessions[sid].label == "proj-a" then
      leftover = leftover + 1
    end
  end
  assert_eq(leftover, 0, "removed the empty session created for the failed move")
  assert_eq(#state.sessions["s1"].windows, 1, "left the tab in its original session")
end)

test("live grouping prefers the session that already holds the group", function()
  local mock, state = make_mock_rex({
    current_session_id = "s3",
    sessions = {
      {
        session_id = "s1",
        label = "proj-a",
        windows = { make_win("w1", "b1", "notes") },
      },
      {
        session_id = "s2",
        label = "proj-a",
        windows = { make_win("w2", "b2", "proj-a") },
      },
      {
        session_id = "s3",
        label = "scratch",
        windows = { make_win("w3", "b3", "Window b3") },
      },
    },
    pwds = {
      b1 = { pwd = "/Users/dev/notes" },
      b2 = { pwd = "/Users/dev/proj-a" },
      b3 = { pwd = "/Users/dev/proj-a" },
    },
    procs = {
      b1 = { home = "/Users/dev" },
      b2 = { home = "/Users/dev" },
      b3 = { home = "/Users/dev" },
    },
  })
  _G.rex = mock
  local stats = plugin._place({
    cleanup_empty = false,
    _file_exists = function()
      return false
    end,
  }, {
    session_id = "s3",
    block_id = "b3",
  }, {})
  assert_eq(stats.moved, 1, "moved the changed tab")
  assert_eq(state.transfers[1].to, "s2", "joined the session whose tabs already match")
end)

test("disagreeing panes are left in place", function()
  local mock, state = make_mock_rex({
    current_session_id = "s1",
    sessions = {
      {
        session_id = "s1",
        label = "mixed",
        windows = {
          {
            window_id = "w1",
            label = "Window aa",
            focused_block_id = "b1",
            layers = {
              {
                blocks = {
                  { block_id = "b1", creator_name = "com.superlogical.terminal" },
                  { block_id = "b2", creator_name = "com.superlogical.terminal" },
                },
              },
            },
          },
        },
      },
    },
    pwds = {
      b1 = { pwd = "/Users/dev/proj-a" },
      b2 = { pwd = "/Users/dev/proj-b" },
    },
    procs = {
      b1 = { home = "/Users/dev" },
      b2 = { home = "/Users/dev" },
    },
  })
  _G.rex = mock
  local scanned = plugin._scan_workspace("s1", {
    _file_exists = function()
      return false
    end,
  })
  assert_eq(scanned.windows[1].skip, "panes", "marked the split tab")
  local stats = plugin._place({
    _file_exists = function()
      return false
    end,
  }, {
    session_id = "s1",
    block_id = "b1",
  }, {})
  assert_eq(stats.skipped, "panes", "did not move a split tab")
  assert_eq(#state.transfers, 0, "no transfer")
end)

test("rewrite without a shortcut context keeps the visible tab selected", function()
  local mock, state = make_mock_rex({
    clients = {
      { client_id = "app-live", connection_state = "connected" },
    },
    window_title = "scratch - inbox",
    sessions = {
      {
        session_id = "s0",
        label = "Home",
        active_window_id = "w0",
        windows = {
          make_win("w0", "b0", "Home", "app-live"),
        },
      },
      {
        session_id = "s1",
        label = "inbox",
        active_window_id = "w1",
        windows = {
          make_win("w1", "b1", "scratch", "app-live"),
          make_win("w2", "b2", "frontend"),
        },
      },
    },
    pwds = {
      b0 = { pwd = "/Users/dev" },
      b1 = { pwd = "/tmp/scratch" },
      b2 = { pwd = "/tmp/acme-shop/frontend" },
    },
    procs = {
      b0 = { home = "/Users/dev" },
      b1 = { home = "/Users/dev" },
      b2 = { home = "/Users/dev" },
    },
  })
  _G.rex = mock

  plugin.setup({ shortcut_mode = "tidy_only", key = false, ignore_sessions = { "Home" } })
  local res = state.registered_action.run({}, { mode = "tidy_only" })
  assert_eq(res.moved, 2, "moved both inbox tabs")
  assert_eq(state.sessions["s1"], nil, "destroyed the emptied inbox")
  local selected = nil
  for _, item in ipairs(state.performed) do
    if item.action == "session.select" then
      selected = item
    end
  end
  assert_eq(selected ~= nil, true, "asked the app to keep the visible tab")
  assert_eq(selected.args.window_id, "w1", "kept the tab that was on screen")
  local dest = nil
  for _, sid in ipairs(state.session_order) do
    local s = state.sessions[sid]
    if s and s.label == "scratch" then
      dest = sid
    end
  end
  assert_eq(selected.args.session_id, dest, "followed the visible tab into its new group")
  local select_at, destroy_at = nil, nil
  for i, op in ipairs(state.ops) do
    if op == "session.select" and not select_at then
      select_at = i
    end
    if op == "session.destroy" and not destroy_at then
      destroy_at = i
    end
  end
  assert_eq(
    select_at ~= nil and destroy_at ~= nil and select_at < destroy_at,
    true,
    "selected the visible tab before destroying inbox"
  )
end)

test("live grouping selects the moved tab on the app that accepts Remote Control", function()
  local mock, state = make_mock_rex({
    current_session_id = "s1",
    clients = {
      { client_id = "app-old", connection_state = "connected" },
      { client_id = "app-live", connection_state = "connected" },
    },
    refused_clients = { ["app-old"] = true },
    sessions = {
      {
        session_id = "s1",
        label = "rex-autogroup",
        active_window_id = "w1",
        windows = {
          make_win("w1", "b1", "rex-autogroup"),
          make_win("w2", "b2", "rex-autogroup"),
        },
      },
    },
    pwds = {
      b1 = { pwd = "/Users/dev/rex-autogroup" },
      b2 = { pwd = "/Users/dev" },
    },
    procs = {
      b1 = { home = "/Users/dev" },
      b2 = { home = "/Users/dev" },
    },
  })
  _G.rex = mock
  local stats = plugin._place({
    _file_exists = function()
      return false
    end,
  }, {
    session_id = "s1",
    block_id = "b2",
  }, {})
  assert_eq(stats.moved, 1, "moved the tab that changed directory")
  local selected = nil
  for _, item in ipairs(state.performed) do
    if item.action == "session.select" then
      selected = item
    end
  end
  assert_eq(selected ~= nil, true, "asked an app to follow the moved tab")
  assert_eq(selected.client_id, "app-live", "selected on the app that accepts Remote Control")
  assert_eq(selected.args.window_id, "w2", "kept the tab that changed directory selected")
  local dest = nil
  for _, sid in ipairs(state.session_order) do
    local s = state.sessions[sid]
    if s and s.label == "Home" then
      dest = sid
    end
  end
  assert_eq(selected.args.session_id, dest, "followed the tab into its new group")
end)

print(string.format("\nSummary: %d passed, %d failed", passed, failed))
if failed > 0 then
  os.exit(1)
end
