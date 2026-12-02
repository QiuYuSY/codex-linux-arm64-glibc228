#!/usr/bin/env bash
# Repack official OpenAI chatgpt_arm64.deb into glibc-2.28-compatible Linux ARM64 packages:
#   1. Portable tarball (.tar.gz) with one-click installer + bundled Chrome extension
#   2. Single-file AppImage (.AppImage)
#   3. Debian 10 / UOS / Kylin V10 compatible .deb
set -euo pipefail

DEB_PATH=""
COMPAT_LIB_DIR=""
CHROME_EXT_DIR=""
OUT_DIR=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --deb) DEB_PATH="$2"; shift 2 ;;
    --compat-lib) COMPAT_LIB_DIR="$2"; shift 2 ;;
    --chrome-ext-dir) CHROME_EXT_DIR="$2"; shift 2 ;;
    --out-dir) OUT_DIR="$2"; shift 2 ;;
    *) echo "Unknown arg: $1" >&2; exit 1 ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"

STAGE="build-work/repack-stage"
rm -rf "$STAGE"
mkdir -p "$STAGE/deb-root" "$STAGE/portable" "$STAGE/appdir"

echo "=== Extracting official .deb ==="
dpkg-deb -R "$DEB_PATH" "$STAGE/deb-root"
APP_VERSION="$(dpkg-deb -f "$DEB_PATH" Version)"
echo "Detected Codex/ChatGPT version: $APP_VERSION"

APP_ROOT="$STAGE/deb-root/usr/lib/chatgpt"
if [[ ! -f "$APP_ROOT/ChatGPT" ]]; then
  echo "ERROR: Expected $APP_ROOT/ChatGPT inside .deb" >&2
  exit 1
fi

echo "=== Injecting glibc-2.28 compat-lib/ (without modifying signed plugins or ChatGPT binary) ==="
mkdir -p "$APP_ROOT/compat-lib"
cp -a "$COMPAT_LIB_DIR/." "$APP_ROOT/compat-lib/"

# Set $ORIGIN RPATH inside compat-lib itself and on the 3 small .node addons that need compat-lib.
# IMPORTANT: We deliberately DO NOT run patchelf on the 323MB ChatGPT binary or touch resources/plugins/openai-bundled/
# (whose RSA signatures live in resources/plugin-signatures/).
for so in "$APP_ROOT/compat-lib"/*.so*; do
  if [[ -f "$so" ]] && [[ ! -L "$so" ]]; then
    patchelf --force-rpath --set-rpath '$ORIGIN' "$so" || true
  fi
done

for addon in \
  "$APP_ROOT/resources/native/hid-topology-watcher.node" \
  "$APP_ROOT/resources/native/shared-texture.node" \
  "$APP_ROOT/resources/native/remote-control-device-key.node"; do
  if [[ -f "$addon" ]]; then
    patchelf --force-rpath --set-rpath '$ORIGIN/../../compat-lib' "$addon"
  fi
done

# Install wrapper & setup script into APP_ROOT
cp "$SCRIPT_DIR/codex-wrapper.sh" "$APP_ROOT/codex-launcher"
cp "$SCRIPT_DIR/setup-plugins-and-mcp.sh" "$APP_ROOT/setup-plugins-and-mcp.sh"
chmod 755 "$APP_ROOT/codex-launcher" "$APP_ROOT/setup-plugins-and-mcp.sh"

# Ensure usr/bin symlinks point to codex-launcher
mkdir -p "$STAGE/deb-root/usr/bin"
ln -sfn ../lib/chatgpt/codex-launcher "$STAGE/deb-root/usr/bin/chatgpt"
ln -sfn ../lib/chatgpt/codex-launcher "$STAGE/deb-root/usr/bin/codex-desktop"

# Bundle Chrome extension into /usr/share/chatgpt/chrome-extension/
if [[ -d "$CHROME_EXT_DIR" ]]; then
  mkdir -p "$STAGE/deb-root/usr/share/chatgpt/chrome-extension"
  cp -a "$CHROME_EXT_DIR"/*.crx "$STAGE/deb-root/usr/share/chatgpt/chrome-extension/" 2>/dev/null || true
  cp -a "$CHROME_EXT_DIR"/*-unpacked.zip "$STAGE/deb-root/usr/share/chatgpt/chrome-extension/" 2>/dev/null || true
  # Also publish extension files directly into dist/
  cp -a "$CHROME_EXT_DIR"/*.crx "$OUT_DIR/" 2>/dev/null || true
  cp -a "$CHROME_EXT_DIR"/*-unpacked.zip "$OUT_DIR/" 2>/dev/null || true
fi

# Locate app icon
ICON_PNG="$(find "$STAGE/deb-root/usr/share/icons" -name 'chatgpt.png' 2>/dev/null | sort -r | head -n 1 || true)"

# ---------------------------------------------------------------------------
# Artifact 1: Portable .tar.gz (works on ANY Linux ARM64 glibc 2.28+ distro)
# ---------------------------------------------------------------------------
echo "=== Building portable .tar.gz ==="
PORTABLE_NAME="codex-desktop-${APP_VERSION}-linux-arm64-glibc228"
PORTABLE_DIR="$STAGE/portable/$PORTABLE_NAME"
mkdir -p "$PORTABLE_DIR/app" "$PORTABLE_DIR/share" "$PORTABLE_DIR/chrome-extension"
cp -a "$APP_ROOT/." "$PORTABLE_DIR/app/"
cp "$SCRIPT_DIR/install-portable.sh" "$PORTABLE_DIR/install.sh"
chmod 755 "$PORTABLE_DIR/install.sh"
if [[ -n "$ICON_PNG" ]] && [[ -f "$ICON_PNG" ]]; then
  cp "$ICON_PNG" "$PORTABLE_DIR/share/chatgpt.png"
fi
if [[ -d "$CHROME_EXT_DIR" ]]; then
  cp -a "$CHROME_EXT_DIR"/*.crx "$PORTABLE_DIR/chrome-extension/" 2>/dev/null || true
  cp -a "$CHROME_EXT_DIR"/*-unpacked.zip "$PORTABLE_DIR/chrome-extension/" 2>/dev/null || true
fi

tar -C "$STAGE/portable" -czf "$OUT_DIR/${PORTABLE_NAME}.tar.gz" "$PORTABLE_NAME"
echo "Built: $OUT_DIR/${PORTABLE_NAME}.tar.gz"

# ---------------------------------------------------------------------------
# Artifact 2: Single-file ARM64 AppImage
# ---------------------------------------------------------------------------
echo "=== Building ARM64 AppImage ==="
APPDIR="$STAGE/appdir/CodexDesktop.AppDir"
mkdir -p "$APPDIR/usr/lib/chatgpt"
cp -a "$APP_ROOT/." "$APPDIR/usr/lib/chatgpt/"

if [[ -n "$ICON_PNG" ]] && [[ -f "$ICON_PNG" ]]; then
  cp "$ICON_PNG" "$APPDIR/chatgpt.png"
  cp "$ICON_PNG" "$APPDIR/.DirIcon"
else
  # Minimal valid 1x1 PNG fallback if icon path changes upstream
  python3 -c 'import base64; open("'"$APPDIR/chatgpt.png"'","wb").write(base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="))'
  cp "$APPDIR/chatgpt.png" "$APPDIR/.DirIcon"
fi

cat > "$APPDIR/chatgpt.desktop" <<'EOF'
[Desktop Entry]
Name=ChatGPT
Comment=ChatGPT & Codex Desktop by OpenAI (ARM64 glibc 2.28)
Exec=codex-launcher %U
Icon=chatgpt
Type=Application
Categories=Development;Utility;
EOF

cat > "$APPDIR/AppRun" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
HERE="$(dirname "$(readlink -f "$0")")"
exec "$HERE/usr/lib/chatgpt/codex-launcher" "$@"
EOF
chmod 755 "$APPDIR/AppRun"

APPIMAGETOOL="build-work/appimagetool-aarch64.AppImage"
if [[ ! -x "$APPIMAGETOOL" ]]; then
  ARCH_NOW="$(uname -m)"
  if [[ "$ARCH_NOW" == "aarch64" || "$ARCH_NOW" == "arm64" ]]; then
    TOOL_URL="https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-aarch64.AppImage"
  else
    TOOL_URL="https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-x86_64.AppImage"
  fi
  curl -fL --retry 3 "$TOOL_URL" -o "$APPIMAGETOOL"
  chmod +x "$APPIMAGETOOL"
fi

ARCH=aarch64 "$APPIMAGETOOL" --appimage-extract-and-run --no-appstream \
  "$APPDIR" "$OUT_DIR/${PORTABLE_NAME}.AppImage"
chmod +x "$OUT_DIR/${PORTABLE_NAME}.AppImage"
echo "Built: $OUT_DIR/${PORTABLE_NAME}.AppImage"

# ---------------------------------------------------------------------------
# Artifact 3: glibc-2.28-compatible .deb (Debian 10 / UOS 20 / Kylin V10)
# ---------------------------------------------------------------------------
echo "=== Building glibc 2.28 compatible .deb ==="
# Relax Depends: remove libssl3, libstdc++6 (>= 9), libtss2-* (all bundled in compat-lib/)
# and allow libgcc1 | libgcc-s1 (Debian 10 uses libgcc1 instead of libgcc-s1).
cat > "$STAGE/deb-root/DEBIAN/control" <<EOF
Package: chatgpt
Version: ${APP_VERSION}-glibc228
Section: utils
Priority: optional
Architecture: arm64
Depends: libasound2 (>= 1.0.17), libatk-bridge2.0-0 (>= 2.5.3), libatk1.0-0, libatspi2.0-0 (>= 2.9.90), libc6 (>= 2.28), libcairo2 (>= 1.14.0), libcups2 (>= 1.7.0), libdbus-1-3 (>= 1.9.14), libexpat1, libgbm1, libgcc1 | libgcc-s1, libgdk-pixbuf2.0-0 | libgdk-pixbuf-2.0-0, libgl1, libglib2.0-0 (>= 2.49.3), libgtk-3-0 (>= 3.9.10), libnotify4, libnspr4, libnss3 (>= 2:3.30), libpango-1.0-0 (>= 1.14.0), libstdc++6, libudev1 (>= 183), libusb-1.0-0, libx11-6, libx11-xcb1, libxcb-dri3-0, libxcb1, libxcomposite1, libxdamage1, libxext6, libxfixes3, libxkbcommon0 (>= 0.5.0), libxrandr2, xdg-utils, xz-utils
Recommends: git
Maintainer: Repackaged for Linux ARM64 glibc 2.28 (Upstream: OpenAI)
Homepage: https://developers.openai.com/codex/app
Description: ChatGPT & Codex Desktop by OpenAI (Linux ARM64 glibc 2.28 compatible)
 Repackaged official OpenAI ChatGPT/Codex Desktop for Linux ARM64 with bundled
 glibc-2.28-compatible libstdc++.so.6, libgcc_s.so.1, libcrypto.so.3, and
 libtss2-*.so.0, plus pre-configured official Chrome plugin & MCP helpers.
EOF

# Replace postinst so it does not fail on old Debian 10 / UOS without AppArmor 4.0 or deb822 apt sources
cat > "$STAGE/deb-root/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if [ -f /usr/lib/chatgpt/chrome-sandbox ]; then
  chown root:root /usr/lib/chatgpt/chrome-sandbox || true
  chmod 4755 /usr/lib/chatgpt/chrome-sandbox || true
fi
update-desktop-database >/dev/null 2>&1 || true
EOF
chmod 755 "$STAGE/deb-root/DEBIAN/postinst"

# Remove upstream AppArmor 4.0 conffile that breaks older apparmor parsers on glibc 2.28 distros
rm -f "$STAGE/deb-root/etc/apparmor.d/chatgpt" "$STAGE/deb-root/DEBIAN/conffiles" "$STAGE/deb-root/DEBIAN/prerm"

dpkg-deb --root-owner-group -Zxz --build "$STAGE/deb-root" "$OUT_DIR/codex-desktop-${APP_VERSION}-arm64-glibc228.deb"
echo "Built: $OUT_DIR/codex-desktop-${APP_VERSION}-arm64-glibc228.deb"
