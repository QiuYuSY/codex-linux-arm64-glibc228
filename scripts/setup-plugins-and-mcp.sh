#!/usr/bin/env bash
# Configure official OpenAI Codex Desktop bundled plugins, Chrome Native Messaging Host,
# and optional official Google chrome-devtools-mcp in ~/.codex/config.toml.
# Idempotent: safe to run multiple times without overwriting existing user config.
set -euo pipefail

APP_DIR=""
WITH_DEVTOOLS_MCP="0"
QUIET="0"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --app-dir)
      APP_DIR="$2"
      shift 2
      ;;
    --with-devtools-mcp)
      WITH_DEVTOOLS_MCP="1"
      shift
      ;;
    --quiet)
      QUIET="1"
      shift
      ;;
    -h|--help)
      echo "Usage: $0 --app-dir <codex-app-dir> [--with-devtools-mcp] [--quiet]"
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

log() {
  if [[ "$QUIET" != "1" ]]; then
    echo "$@"
  fi
}

if [[ -z "$APP_DIR" ]]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  if [[ -f "$SCRIPT_DIR/ChatGPT" ]]; then
    APP_DIR="$SCRIPT_DIR"
  elif [[ -f "$SCRIPT_DIR/../ChatGPT" ]]; then
    APP_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
  elif [[ -f "/usr/lib/chatgpt/ChatGPT" ]]; then
    APP_DIR="/usr/lib/chatgpt"
  elif [[ -f "$HOME/.local/opt/codex-desktop/ChatGPT" ]]; then
    APP_DIR="$HOME/.local/opt/codex-desktop"
  else
    echo "ERROR: Cannot locate Codex/ChatGPT app directory. Pass --app-dir <path>." >&2
    exit 1
  fi
fi

EXT_HOST_SRC="$APP_DIR/resources/plugins/openai-bundled/plugins/chrome/extension-host/linux/arm64/extension-host"
if [[ ! -x "$EXT_HOST_SRC" ]]; then
  echo "ERROR: Official Chrome extension-host binary not found at: $EXT_HOST_SRC" >&2
  exit 1
fi

# When launched from an AppImage (/tmp/.mount_*), the mount point disappears on exit.
# Copy the self-contained extension-host (max GLIBC 2.25, no extra libs needed) to a permanent user path.
EXT_HOST_TARGET="$EXT_HOST_SRC"
if [[ "$APP_DIR" == /tmp/.mount_* ]] || [[ -n "${APPIMAGE:-}" ]]; then
  STABLE_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/codex-desktop"
  mkdir -p "$STABLE_DIR"
  EXT_HOST_TARGET="$STABLE_DIR/extension-host"
  if [[ ! -f "$EXT_HOST_TARGET" ]] || ! cmp -s "$EXT_HOST_SRC" "$EXT_HOST_TARGET"; then
    cp -f "$EXT_HOST_SRC" "$EXT_HOST_TARGET"
    chmod 755 "$EXT_HOST_TARGET"
  fi
fi

# 1. Register Chrome Native Messaging Host manifest for all supported Linux Chromium-based browsers
# Matches OpenAI's official installManifest.mjs exactly:
#   host name: com.openai.codexextension
#   allowed_origins: Chrome Web Store ID + Edge Add-ons ID
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
CHROME_HOME="${CHROME_CONFIG_HOME:-$CONFIG_HOME}"

MANIFEST_JSON=$(cat <<EOF
{
  "allowed_origins": [
    "chrome-extension://hehggadaopoacecdllhhajmbjkdcmajg/",
    "chrome-extension://odlomjlbamekndcpllcnffbgeohgkmjh/"
  ],
  "description": "ChatGPT browser native messaging host",
  "name": "com.openai.codexextension",
  "path": "${EXT_HOST_TARGET}",
  "type": "stdio"
}
EOF
)

CHROME_DIRS=(
  "$CHROME_HOME/google-chrome/NativeMessagingHosts"
  "$CHROME_HOME/chromium/NativeMessagingHosts"
  "$CHROME_HOME/google-chrome-beta/NativeMessagingHosts"
  "$CHROME_HOME/google-chrome-unstable/NativeMessagingHosts"
  "$CHROME_HOME/google-chrome-for-testing/NativeMessagingHosts"
  "$CONFIG_HOME/microsoft-edge/NativeMessagingHosts"
  "$CONFIG_HOME/BraveSoftware/Brave-Browser/NativeMessagingHosts"
  "$CONFIG_HOME/opera/NativeMessagingHosts"
  "$CONFIG_HOME/vivaldi/NativeMessagingHosts"
)

for dir in "${CHROME_DIRS[@]}"; do
  mkdir -p "$dir"
  printf '%s\n' "$MANIFEST_JSON" > "$dir/com.openai.codexextension.json"
done
log "[OK] Registered Chrome Native Messaging Host (com.openai.codexextension) -> $EXT_HOST_TARGET"

# 2. Enable official bundled plugins in ~/.codex/config.toml (idempotent)
CODEX_DIR="${CODEX_HOME:-$HOME/.codex}"
CONFIG_TOML="$CODEX_DIR/config.toml"
mkdir -p "$CODEX_DIR"
touch "$CONFIG_TOML"

ensure_toml_section() {
  local header="$1"
  local body="$2"
  if ! grep -Fqx "$header" "$CONFIG_TOML"; then
    {
      echo ""
      echo "$header"
      echo "$body"
    } >> "$CONFIG_TOML"
    log "[OK] Added $header to $CONFIG_TOML"
  fi
}

ensure_toml_section '[plugins."chrome@openai-bundled"]' 'enabled = true'
ensure_toml_section '[plugins."browser@openai-bundled"]' 'enabled = true'
ensure_toml_section '[plugins."codex-app-tools@openai-bundled"]' 'enabled = true'
ensure_toml_section '[plugins."unified-computer-use@openai-bundled"]' 'enabled = true'

# 3. Optional: add official Google Chrome DevTools MCP (works via CDP alongside official Chrome extension)
if [[ "$WITH_DEVTOOLS_MCP" == "1" ]]; then
  if ! grep -Fq '[mcp_servers.chrome-devtools]' "$CONFIG_TOML"; then
    {
      echo ""
      echo "# Official Google Chrome DevTools MCP (optional CDP fallback alongside official Chrome extension)"
      echo "[mcp_servers.chrome-devtools]"
      echo 'command = "npx"'
      echo 'args = ["-y", "chrome-devtools-mcp@latest"]'
    } >> "$CONFIG_TOML"
    log "[OK] Added [mcp_servers.chrome-devtools] to $CONFIG_TOML"
  fi
fi

log "[DONE] Codex official Chrome plugin, Browser plugin, and MCP configuration completed."
