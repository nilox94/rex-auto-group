#!/usr/bin/env bash
set -euo pipefail

REPO_URL="${REX_AUTO_GROUP_REPO_URL:-https://raw.githubusercontent.com/nilox94/rex-auto-group/main}"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/rex"
INIT_PATH="$CONFIG_DIR/init.lua"

mkdir -p "$CONFIG_DIR/auto_group"

download() {
  local url="$1"
  local dest="$2"
  local tmp
  tmp="$(mktemp "${dest}.XXXXXX")"
  curl -fsSL "$url" -o "$tmp"
  mv "$tmp" "$dest"
}

echo "Downloading Auto Group into $CONFIG_DIR"
download "$REPO_URL/auto_group.lua" "$CONFIG_DIR/auto_group.lua"
for file in strings.lua names.lua scan.lua plan.lua apply.lua focus.lua watch.lua; do
  download "$REPO_URL/auto_group/$file" "$CONFIG_DIR/auto_group/$file"
done

if [ ! -f "$INIT_PATH" ]; then
  touch "$INIT_PATH"
fi

if ! grep -q 'require("auto_group")' "$INIT_PATH" && ! grep -q "require('auto_group')" "$INIT_PATH"; then
  cat >> "$INIT_PATH" <<'EOF'

-- Auto Group Sessions (Shift+Cmd+O). Live grouping is on by default.
require("auto_group").setup{}
EOF
  echo "Added require(\"auto_group\").setup{} to $INIT_PATH"
else
  echo "auto_group is already configured in $INIT_PATH"
fi

if command -v rex >/dev/null 2>&1; then
  echo "Reloading Rex configuration..."
  command rex config reload
  remote_state="$(command rex "do" --all -e 'local list = rex.call("client.list", { kinds = { "app" } }); local clients = list and list.clients or {}; if #clients == 0 then return "unknown" end; local function refused(err) local text = tostring(err or ""); if type(err) == "table" then text = tostring(err.message or err.code or err) end; return text:find("Remote Control", 1, true) or text:find("not accepting actions", 1, true) end; local saw_refusal = false; for _, app in ipairs(clients) do if app.client_id and app.connection_state ~= "lost" then local _, err = rex.call("client.perform", { client_id = app.client_id, action = "client.update.status", args = {}, timeout_ms = 3000 }); if not err then else if refused(err) then saw_refusal = true else local text = tostring(err or ""); if type(err) == "table" then text = tostring(err.message or err.code or err) end; if text:find("not_supported", 1, true) or text:find("not supported", 1, true) then _, err = rex.call("client.perform", { client_id = app.client_id, action = "session.expand", args = {}, timeout_ms = 3000 }); if refused(err) then saw_refusal = true end; end; end; end; end; end; if saw_refusal then return "off" end; return "on"' 2>/dev/null || true)"
  if printf '%s' "$remote_state" | grep -q 'off'; then
    echo
    echo "Turn on Remote Control in Rex Settings → General."
    echo "Auto Group needs it to keep the current tab selected after a directory change."
  fi
else
  echo "Note: 'rex' CLI not found in PATH. Run 'rex config reload' to activate."
fi

echo "Done! Press Shift+Cmd+O in Rex, or open the Command Palette and search for Auto Group Sessions."
