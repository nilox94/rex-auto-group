local M = {}

-- Rex picks an unused adjective-noun label, such as quiet-meadow, when a
-- session is created without a name. These are the words observed from that
-- generator. A user label such as my-app is left alone.
local ADJECTIVES = {
  amber = true,
  arid = true,
  bold = true,
  brave = true,
  calm = true,
  cosmic = true,
  crisp = true,
  dawn = true,
  drifting = true,
  dusty = true,
  eager = true,
  electric = true,
  fading = true,
  floral = true,
  gentle = true,
  hidden = true,
  humming = true,
  icy = true,
  lively = true,
  lunar = true,
  misty = true,
  morning = true,
  polished = true,
  quiet = true,
  restless = true,
  rolling = true,
  shy = true,
  silent = true,
  solar = true,
  sparkling = true,
  still = true,
  sunlit = true,
  tidal = true,
  twilight = true,
  wandering = true,
  wispy = true,
}

local NOUNS = {
  alcove = true,
  atoll = true,
  basin = true,
  bay = true,
  bluff = true,
  brook = true,
  canyon = true,
  cedar = true,
  cliff = true,
  cove = true,
  creek = true,
  delta = true,
  dune = true,
  ember = true,
  fjord = true,
  forest = true,
  glade = true,
  grotto = true,
  harbour = true,
  hollow = true,
  isle = true,
  lagoon = true,
  marsh = true,
  meadow = true,
  mesa = true,
  moor = true,
  narrows = true,
  oasis = true,
  orchard = true,
  pine = true,
  prairie = true,
  quarry = true,
  reef = true,
  ridge = true,
  river = true,
  savanna = true,
  shoal = true,
  sierra = true,
  spire = true,
  steppe = true,
  strait = true,
  summit = true,
  terrace = true,
  thicket = true,
  tundra = true,
  vale = true,
  valley = true,
  willow = true,
}

local SHELL_NAMES = {
  zsh = true,
  bash = true,
  fish = true,
  sh = true,
  dash = true,
  ksh = true,
  tcsh = true,
  csh = true,
  nu = true,
  pwsh = true,
  powershell = true,
  login = true,
}

function M.trim_trailing_slash(path)
  if not path or path == "" then
    return nil
  end
  if path == "/" then
    return "/"
  end
  return (path:gsub("/+$", ""))
end

function M.parent_dir(path)
  if not path or path == "" or path == "/" then
    return nil
  end
  local parent = path:match("^(.*)/[^/]+$")
  if not parent or parent == "" then
    return "/"
  end
  return parent
end

function M.basename(path)
  if not path or path == "" then
    return nil
  end
  if path == "/" then
    return "/"
  end
  return path:match("([^/]+)$")
end

function M.file_exists(path)
  local f = io.open(path, "r")
  if f then
    f:close()
    return true
  end
  return false
end

local function url_decode(s)
  if not s then
    return nil
  end
  return (s:gsub("%%(%x%x)", function(hex)
    return string.char(tonumber(hex, 16))
  end))
end

function M.parse_pwd(value)
  if not value or value == "" then
    return nil
  end
  if value:sub(1, 7) ~= "file://" then
    return M.trim_trailing_slash(value)
  end
  local rest = url_decode(value:sub(8))
  if not rest or rest == "" then
    return nil
  end
  if rest:sub(1, 1) == "/" then
    return M.trim_trailing_slash(rest)
  end
  local path = rest:match("^[^/]+(/.*)$")
  return M.trim_trailing_slash(path)
end

function M.is_auto_session_label(label)
  if not label or label == "" then
    return true
  end
  if label:match("^Window %x+$") then
    return true
  end
  local adjective, noun = label:match("^([a-z]+)%-([a-z]+)$")
  return adjective ~= nil and ADJECTIVES[adjective] and NOUNS[noun] or false
end

function M.is_default_window_label(label)
  if not label or label == "" then
    return true
  end
  return label:match("^Window %x+$") ~= nil
end

local function process_name(proc)
  if not proc then
    return nil
  end
  local name = proc.name or proc.argv0 or ""
  name = name:match("([^/]+)$") or name
  name = name:gsub("^%-", "")
  return name:lower()
end

local function is_shell_process(proc)
  local name = process_name(proc)
  return name and SHELL_NAMES[name] or false
end

function M.shell_cwd(proc)
  if not proc then
    return nil
  end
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
  local cur = M.trim_trailing_slash(dir)
  local norm_home = M.trim_trailing_slash(home)
  local depth = 0
  while cur and cur ~= "/" and cur ~= "" and depth < 64 do
    if norm_home and cur == norm_home then
      return nil
    end
    if file_exists(cur .. "/.git/HEAD") or file_exists(cur .. "/.git") then
      return cur
    end
    local parent = M.parent_dir(cur)
    if not parent or parent == cur then
      break
    end
    cur = parent
    depth = depth + 1
  end
  return nil
end

function M.group_identity_from_cwd(cwd, home, cfg)
  cfg = cfg or {}
  local file_exists = cfg._file_exists or M.file_exists
  local parsed = M.parse_pwd(cwd)
  local norm_cwd = M.trim_trailing_slash(parsed)
  if not norm_cwd then
    return nil
  end

  local aliases = cfg.aliases or {}
  if aliases[norm_cwd] then
    return { alias = aliases[norm_cwd], target_dir = norm_cwd }
  end

  local norm_home = M.trim_trailing_slash(home)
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

  local name = M.basename(target_dir)
  if not name or name == "" or name == "/" then
    return { root = true, target_dir = target_dir, base = cfg.root_label or "Root" }
  end

  if aliases[name] then
    return { alias = aliases[name], target_dir = target_dir }
  end

  return { target_dir = target_dir, base = name }
end

function M.group_name_from_cwd(cwd, home, cfg)
  local identity = M.group_identity_from_cwd(cwd, home, cfg)
  if not identity then
    return nil
  end
  return identity.alias or identity.base
end

local function path_suffix(path, parts)
  local bits = {}
  local cur = path
  for _ = 1, parts do
    local name = M.basename(cur)
    if not name then
      break
    end
    table.insert(bits, 1, name)
    cur = M.parent_dir(cur)
    if not cur then
      break
    end
  end
  return table.concat(bits, "/")
end

function M.assign_group_names(identities)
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
        for _ in pairs(dirs) do
          count = count + 1
        end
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
          if unique then
            break
          end
          parts = parts + 1
          candidate = path_suffix(identity.target_dir, parts)
        end
        names[i] = candidate
      end
    end
  end

  return names
end

return M
