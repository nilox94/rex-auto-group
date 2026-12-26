#!/usr/bin/env bash
set -euo pipefail

REPO_URL="${REX_AUTO_GROUP_REPO_URL:-https://raw.githubusercontent.com/nilox94/rex-auto-group/main}"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/rex"
INIT_PATH="$CONFIG_DIR/init.lua"

mkdir -p "$CONFIG_DIR/auto_group"

echo "Downloading Auto Group into $CONFIG_DIR"
curl -fsSL "$REPO_URL/auto_group.lua" -o "$CONFIG_DIR/auto_group.lua"
for file in strings.lua names.lua scan.lua plan.lua apply.lua focus.lua watch.lua; do
  curl -fsSL "$REPO_URL/auto_group/$file" -o "$CONFIG_DIR/auto_group/$file"
done

if [ ! -f "$INIT_PATH" ]; then
  touch "$INIT_PATH"
fi

if ! grep -q 'require("auto_group")' "$INIT_PATH" && ! grep -q "require('auto_group')" "$INIT_PATH"; then
  cat >> "$INIT_PATH" <<'EOF'

-- Auto Group Sessions (Shift+Cmd+O)
require("auto_group").setup{
  auto_group = true,
}
EOF
  echo "Added require(\"auto_group\").setup{} to $INIT_PATH"
else
  echo "auto_group is already configured in $INIT_PATH"
fi

if command -v rex >/dev/null 2>&1; then
  echo "Reloading Rex configuration..."
  command rex config reload
  remote_state="$(command rex "do" --all -e 'local list = rex.call("client.list", { kinds = { "app" } }); local app = list and list.clients and list.clients[1]; if not app then return "unknown" end; local _, err = rex.call("client.perform", { client_id = app.client_id, action = "session.expand", args = {}, timeout_ms = 3000 }); if err and (tostring(err):find("Remote Control", 1, true) or tostring(err):find("not accepting actions", 1, true)) then return "off" end; return "on"' 2>/dev/null || true)"
  if printf '%s' "$remote_state" | grep -q 'off'; then
    echo
    echo "Turn on Remote Control in Rex Settings → General."
    echo "Auto Group needs it so the shortcut can keep the current tab selected after a rewrite."
  fi
else
  echo "Note: 'rex' CLI not found in PATH. Run 'rex config reload' to activate."
fi

echo "Done! Press Shift+Cmd+O in Rex, or open the Command Palette and search for Auto Group Sessions."
