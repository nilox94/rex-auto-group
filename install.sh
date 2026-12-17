#!/usr/bin/env bash
set -euo pipefail

REPO_URL="${REX_TIDY_REPO_URL:-https://raw.githubusercontent.com/yuyongyan29-dev/rex-tidy-sidebar/main}"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/rex"
PLUGIN_PATH="$CONFIG_DIR/tidy_sidebar.lua"
INIT_PATH="$CONFIG_DIR/init.lua"

mkdir -p "$CONFIG_DIR"

echo "Downloading tidy_sidebar.lua -> $PLUGIN_PATH"
curl -fsSL "$REPO_URL/tidy_sidebar.lua" -o "$PLUGIN_PATH"

if [ ! -f "$INIT_PATH" ]; then
  touch "$INIT_PATH"
fi

if ! grep -q 'require("tidy_sidebar")' "$INIT_PATH" && ! grep -q "require('tidy_sidebar')" "$INIT_PATH"; then
  printf '\n-- Tidy Sidebar Sessions (Shift+Cmd+O)\nrequire("tidy_sidebar").setup{}\n' >> "$INIT_PATH"
  echo "Added require(\"tidy_sidebar\").setup{} to $INIT_PATH"
else
  echo "tidy_sidebar is already configured in $INIT_PATH"
fi

if command -v rex >/dev/null 2>&1; then
  echo "Reloading Rex configuration..."
  rex config reload
else
  echo "Note: 'rex' CLI not found in PATH. Run 'rex config reload' to activate."
fi

echo "Done! Press Shift+Cmd+O in Rex (or open Command Palette -> Tidy Sidebar Sessions)."
