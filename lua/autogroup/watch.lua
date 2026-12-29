local apply = require("autogroup.apply")
local focus = require("autogroup.focus")

local M = {}

local function log(level, message)
  if rex.log then
    rex.log(level, "autogroup: " .. message)
  end
end

function M.enabled(cfg)
  return cfg == nil or cfg.autogroup ~= false
end

-- The directory of this plugin, wherever a package manager or a link put it.
local function plugin_dir()
  local info = debug.getinfo(plugin_dir, "S")
  local src = info and info.source
  -- Plain Lua reports "@path"; Rex reports the bare path.
  if not src or src:find("\n", 1, true) or src:sub(1, 1) == "=" then
    return nil
  end
  return (src:gsub("^@", "")):match("^(.*)/[^/]+$") or "."
end

local function entry_path()
  local dir = plugin_dir()
  return dir and (dir .. "/watcher.lua") or nil
end

-- Process state lives outside the plugin directory, which a package manager owns.
local function state_dir()
  local base = os.getenv("XDG_STATE_HOME")
  if not base or base == "" then
    local home = os.getenv("HOME")
    base = ((home and home ~= "") and home or ".") .. "/.local/state"
  end
  return base .. "/rex/autogroup"
end

local function pid_path()
  return state_dir() .. "/watch.pid"
end

local function read_pid()
  local f = io.open(pid_path(), "r")
  if not f then
    return nil
  end
  local line = f:read("*l")
  f:close()
  return tonumber(line)
end

local function write_pid(pid)
  if not pid then
    return
  end
  local f = io.open(pid_path(), "w")
  if not f and rex.exec then
    rex.exec({ "mkdir", "-p", state_dir() })
    f = io.open(pid_path(), "w")
  end
  if f then
    f:write(tostring(pid))
    f:close()
  end
end

local function kill_bin()
  if io.open("/bin/kill", "r") then
    return "/bin/kill"
  end
  return "kill"
end

local function process_command(pid)
  if not pid or not rex.exec then
    return nil
  end
  local r = rex.exec({ "ps", "-o", "command=", "-p", tostring(pid) })
  if r and r.ok and r.stdout and r.stdout ~= "" then
    return (r.stdout:gsub("%s+$", ""))
  end
  return nil
end

-- kill -0 is not enough: a reused pid can belong to an unrelated process.
local function is_watcher(pid)
  local cmd = process_command(pid)
  return cmd ~= nil and cmd:find("/autogroup/watcher.lua", 1, true) ~= nil
end

local function own_pid()
  if not rex.exec then
    return nil
  end
  local r = rex.exec({ "sh", "-c", "echo $PPID" })
  if r and r.ok and r.stdout then
    return tonumber((r.stdout:gsub("%s+$", "")))
  end
  return nil
end

local function testing()
  return rawget(_G, "AUTOGROUP_TEST") == true
end

function M.stop()
  if testing() then
    return
  end
  local pid = read_pid()
  if pid and is_watcher(pid) then
    rex.exec({ kill_bin(), tostring(pid) })
  end
  os.remove(pid_path())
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
    add(
      home
        .. "/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"
    )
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

function M.is_config_check()
  if not rex.exec then
    return false
  end
  local r = rex.exec({ "sh", "-c", "ps -o command= -p $PPID" })
  if not r or not r.stdout then
    return false
  end
  return r.stdout:find("config check", 1, true) ~= nil
end

function M.start(cfg)
  if testing() then
    return
  end
  M.stop()
  local script = entry_path()
  if not script or not file_readable(script) then
    log("warn", "cannot locate the watcher script")
    return
  end
  if not rex.json or not rex.exec or not rex.exec.start then
    log("warn", "auto group needs rex.exec.start")
    return
  end

  local payload, enc_err = rex.json.encode(serializable_cfg(cfg))
  if not payload then
    log("warn", "failed to encode watch config: " .. tostring(enc_err))
    return
  end

  local h, start_err = rex.exec.start({
    find_rex_bin(),
    "do",
    "--all",
    script,
    "--args",
    payload,
  }, { detach = true, stdout = false, stderr = false })
  if not h then
    log("warn", "failed to start watcher: " .. tostring(start_err))
    return
  end

  if h.pid then
    write_pid(h.pid)
  end
end

-- restart=true on config load, so the watcher picks up new arguments.
-- restart=false on the shortcut, which only revives a watcher that died.
function M.sync(cfg, restart)
  if not M.enabled(cfg) then
    M.stop()
    return
  end
  if restart then
    M.start(cfg)
    return
  end
  local pid = read_pid()
  if not (pid and is_watcher(pid)) then
    M.start(cfg)
  end
end

function M.ensure_running(cfg)
  M.sync(cfg, true)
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

function M.listen(cfg)
  cfg = cfg or script_cfg()
  if not M.enabled(cfg) or not rex.on or not rex.after then
    return
  end

  local _, attach_err = rex.call("session.attach_all", { event_scope = "all" })
  if attach_err then
    log("error", "watcher could not attach to sessions: " .. tostring(attach_err))
  end

  local mypid = own_pid()
  write_pid(mypid)

  if focus.remote_control_enabled() == false then
    focus.warn_remote_control(cfg)
  end

  local pending = {}
  local timer = nil
  local running = false

  local function key_for(ctx, ev)
    return (ctx and ctx.block_id) or (ev and ev.window_id) or "session"
  end

  local function flush()
    timer = nil
    if running then
      return
    end
    running = true
    local batch = pending
    pending = {}
    for _, item in pairs(batch) do
      if item.kind == "closed" then
        local ok, err = pcall(apply.cleanup_empty, cfg, item.ctx)
        if not ok then
          log("error", "cleanup failed: " .. tostring(err))
        end
      else
        -- Transferring a tab emits window_created. Placing an already grouped
        -- tab is a no-op, so those echoes do not need a one-second ignore
        -- window that would also drop a real cd.
        local ok, result = pcall(apply.place, cfg, item.ctx, item.ev)
        if not ok then
          log("error", "place failed: " .. tostring(result))
        elseif result and result.error then
          log("warn", "place failed: " .. tostring(result.error))
        end
      end
    end
    running = false
    if next(pending) and not timer then
      timer = rex.after(0.05, flush)
    end
  end

  local function schedule(kind, ctx, ev)
    local key = key_for(ctx, ev)
    pending[key] = {
      kind = kind,
      ctx = {
        session_id = ctx and ctx.session_id,
        block_id = ctx and ctx.block_id,
      },
      ev = ev or {},
    }
    if timer then
      timer:cancel()
    end
    timer = rex.after(0.4, flush)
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

  if rex.every then
    local entry = entry_path()
    rex.every(30, function()
      -- A package manager removed or moved the plugin: nothing is left to
      -- stop this process but itself.
      if entry and not file_readable(entry) then
        log("warn", "plugin files are gone, stopping the watcher")
        if read_pid() == mypid then
          os.remove(pid_path())
        end
        if rex.stop then
          rex.stop(0)
        end
        return
      end
      local pid = read_pid()
      if mypid and pid and pid ~= mypid and is_watcher(pid) then
        log("warn", "another watcher replaced this one")
        if rex.stop then
          rex.stop(0)
        end
        return
      end
      if mypid and (not pid or pid ~= mypid) then
        write_pid(mypid)
      end
    end)
  end
end

return M
