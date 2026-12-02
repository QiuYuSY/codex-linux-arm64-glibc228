#!/usr/bin/env bash
# One-click installer bundled inside the portable Linux ARM64 glibc 2.28 tarball.
set -euo pipefail

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SYSTEM_INSTALL=0
WITH_DEVTOOLS_MCP=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --system)
      SYSTEM_INSTALL=1
      shift
      ;;
    --with-devtools-mcp)
      WITH_DEVTOOLS_MCP=1
      shift
      ;;
    -h|--help)
      echo "Usage: $0 [--system] [--with-devtools-mcp]"
      echo "  --system             Install to /opt/codex-desktop (requires sudo/root)"
      echo "  --with-devtools-mcp  Also add official Google chrome-devtools-mcp to ~/.codex/config.toml"
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

if [[ "$SYSTEM_INSTALL" == "1" ]]; then
  if [[ $EUID -ne 0 ]]; then
    echo "ERROR: --system requires root privileges (run with sudo)." >&2
    exit 1
  fi
  INSTALL_DIR="/opt/codex-desktop"
  BIN_DIR="/usr/local/bin"
  DESKTOP_DIR="/usr/share/applications"
  ICON_DIR="/usr/share/icons/hicolor/512x512/apps"
else
  INSTALL_DIR="$HOME/.local/opt/codex-desktop"
  BIN_DIR="$HOME/.local/bin"
  DESKTOP_DIR="$HOME/.local/share/applications"
  ICON_DIR="$HOME/.local/share/icons/hicolor/512x512/apps"
fi

echo "Installing Codex Desktop (ARM64 glibc 2.28) to: $INSTALL_DIR"
rm -rf "$INSTALL_DIR"
mkdir -p "$INSTALL_DIR" "$BIN_DIR" "$DESKTOP_DIR" "$ICON_DIR"

cp -a "$SRC_DIR/app/." "$INSTALL_DIR/"
if [[ -d "$SRC_DIR/chrome-extension" ]]; then
  cp -a "$SRC_DIR/chrome-extension" "$INSTALL_DIR/chrome-extension"
fi

ln -sfn "$INSTALL_DIR/codex-launcher" "$BIN_DIR/chatgpt"
ln -sfn "$INSTALL_DIR/codex-launcher" "$BIN_DIR/codex-desktop"
ln -sfn "$INSTALL_DIR/resources/codex" "$BIN_DIR/codex"

if [[ -f "$SRC_DIR/share/chatgpt.png" ]]; then
  cp -f "$SRC_DIR/share/chatgpt.png" "$ICON_DIR/chatgpt.png"
fi

cat > "$DESKTOP_DIR/chatgpt.desktop" <<EOF
[Desktop Entry]
Name=ChatGPT (Codex Desktop)
Comment=ChatGPT & Codex by OpenAI (Linux ARM64 glibc 2.28)
GenericName=AI coding assistant
Exec=$INSTALL_DIR/codex-launcher %U
Icon=chatgpt
Type=Application
StartupNotify=true
Categories=Utility;Development;
MimeType=x-scheme-handler/codex;x-scheme-handler/http;x-scheme-handler/https;
EOF

if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database "$DESKTOP_DIR" >/dev/null 2>&1 || true
fi

# Configure official Chrome plugin Native Messaging Host & ~/.codex/config.toml for invoking user
SETUP_ARGS=(--app-dir "$INSTALL_DIR")
if [[ "$WITH_DEVTOOLS_MCP" == "1" ]]; then
  SETUP_ARGS+=(--with-devtools-mcp)
fi

if [[ "$SYSTEM_INSTALL" == "1" ]] && [[ -n "${SUDO_USER:-}" ]]; then
  su - "$SUDO_USER" -c "bash '$INSTALL_DIR/setup-plugins-and-mcp.sh' ${SETUP_ARGS[*]}"
else
  bash "$INSTALL_DIR/setup-plugins-and-mcp.sh" "${SETUP_ARGS[@]}"
fi

echo ""
echo "=================================================================="
echo "Installation complete!"
echo "  Launch desktop app : $BIN_DIR/codex-desktop  (or 'chatgpt')"
echo "  Codex CLI          : $BIN_DIR/codex"
echo "  Diagnostics        : $BIN_DIR/codex-desktop --doctor"
echo "  Chrome Extension   : $INSTALL_DIR/chrome-extension/"
echo "    (Load unpacked ZIP in chrome://extensions -> ID will be hehggadaopoacecdllhhajmbjkdcmajg)"
echo "=================================================================="
if [[ "$SYSTEM_INSTALL" != "1" ]] && [[ ":$PATH:" != *":$BIN_DIR:"* ]]; then
  echo "NOTE: Add '$BIN_DIR' to your PATH (e.g. export PATH=\"\$HOME/.local/bin:\$PATH\")."
fi
