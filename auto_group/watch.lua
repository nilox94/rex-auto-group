local apply = require("auto_group.apply")
local focus = require("auto_group.focus")

local M = {}

local function log(level, message)
  if rex.log then
    rex.log(level, "auto_group: " .. message)
  end
end

function M.enabled(cfg)
  return cfg and cfg.auto_group == true
end

local function module_root()
  local info = debug.getinfo(module_root, "S")
  local src = info and info.source
  if src and src:sub(1, 1) == "@" then
    local path = src:sub(2)
    local dir = path:match("^(.*)/[^/]+$") or "."
    -- watch.lua lives in auto_group/, beside the installed auto_group.lua.
    return dir:match("^(.*)/auto_group$") or dir
  end
  local config_home = os.getenv("XDG_CONFIG_HOME")
  if config_home and config_home ~= "" then
    return config_home .. "/rex"
  end
  local home = os.getenv("HOME")
  if home and home ~= "" then
    return home .. "/.config/rex"
  end
  return "."
end

local function entry_path()
  return module_root() .. "/auto_group.lua"
end

local function pid_path()
  return module_root() .. "/auto_group.watch.pid"
end

local function read_pid()
  local f = io.open(pid_path(), "r")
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

function M.stop()
  local pid = read_pid()
  if pid and pid_alive(pid) then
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

function M.is_config_check()
  if not rex.exec then return false end
  local r = rex.exec({ "sh", "-c", "ps -o command= -p $PPID" })
  if not r or not r.stdout then return false end
  return r.stdout:find("config check", 1, true) ~= nil
end

function M.start(cfg)
  M.stop()
  local script = entry_path()
  if not file_readable(script) then
    log("warn", "cannot locate auto_group.lua for the watcher")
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
    find_rex_bin(), "do", "--all", script, "--args", payload,
  }, { detach = true, stdout = false, stderr = false })
  if not h then
    log("warn", "failed to start watcher: " .. tostring(start_err))
    return
  end

  if h.pid then
    local f = io.open(pid_path(), "w")
    if f then
      f:write(tostring(h.pid))
      f:close()
    end
  end
end

function M.ensure_running(cfg)
  if not M.enabled(cfg) then
    M.stop()
    return
  end
  -- Config load has no client, so Remote Control is checked by the watcher.
  -- Restart so a config reload picks up the new watcher arguments.
  M.start(cfg)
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

  if focus.remote_control_enabled() == false then
    focus.warn_remote_control(cfg)
  end

  local pending = {}
  local ignore_block = {}
  local timer = nil
  local running = false

  local function key_for(ctx, ev)
    return (ctx and ctx.block_id) or (ev and ev.window_id) or "session"
  end

  local function flush()
    timer = nil
    if running then return end
    running = true
    local batch = pending
    pending = {}
    for _, item in pairs(batch) do
      local block_id = item.ctx and item.ctx.block_id
      if item.kind == "closed" then
        local ok, err = pcall(apply.cleanup_empty, cfg, item.ctx)
        if not ok then log("error", "cleanup failed: " .. tostring(err)) end
      elseif not (block_id and ignore_block[block_id]) then
        local ok, result = pcall(apply.place, cfg, item.ctx, item.ev)
        if not ok then
          log("error", "place failed: " .. tostring(result))
        elseif result and result.moved == 1 and block_id then
          ignore_block[block_id] = true
          rex.after(1.0, function()
            ignore_block[block_id] = nil
          end)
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
    if timer then timer:cancel() end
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

  -- If this watcher dies, the next config reload starts it again. While it
  -- is alive, restart only when the pid file no longer matches this process.
  if rex.every then
    rex.every(30, function()
      local pid = read_pid()
      if pid and not pid_alive(pid) then
        log("warn", "watcher pid is stale")
      end
    end)
  end
end

return M
