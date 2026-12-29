-- The live watcher. watch.lua starts this file with `rex do --all`; it is a
-- script, not a module, so nothing should require it.

local src = debug.getinfo(1, "S").source
-- Plain Lua reports "@path"; Rex reports the bare path.
local dir = (src:gsub("^@", "")):match("^(.*)/[^/]+$") or "."

-- The folder that holds the autogroup/ directory, so require("autogroup.x") works.
local root = dir:match("^(.*)/[^/]+$") or (dir == "." and ".." or ".")
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path

local cfg = {}
for k, v in pairs(rex.args or {}) do
  cfg[k] = v
end

require("autogroup.watch").listen(cfg)
