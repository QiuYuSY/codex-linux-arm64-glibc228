#!/usr/bin/env bash
# Linux ARM64 glibc 2.28 runtime wrapper for OpenAI Codex / ChatGPT Desktop.
set -euo pipefail

SELF_PATH="$(readlink -f "$0")"
APP_DIR="$(dirname "$SELF_PATH")"
COMPAT_LIB="$APP_DIR/compat-lib"
SETUP_SCRIPT="$APP_DIR/setup-plugins-and-mcp.sh"

# Handle helper subcommands
case "${1:-}" in
  --setup-chrome)
    shift
    exec bash "$SETUP_SCRIPT" --app-dir "$APP_DIR" "$@"
    ;;
  --doctor)
    echo "=== Codex Desktop ARM64 glibc 2.28 Doctor ==="
    echo "App dir      : $APP_DIR"
    echo "Kernel       : $(uname -a)"
    echo "System glibc : $(ldd --version 2>&1 | head -n 1)"
    echo "Compat libs  : $COMPAT_LIB"
    ls -la "$COMPAT_LIB" 2>/dev/null || echo "  (missing!)"
    echo ""
    echo "=== Native Messaging Host manifests ==="
    for f in \
      "${XDG_CONFIG_HOME:-$HOME/.config}/google-chrome/NativeMessagingHosts/com.openai.codexextension.json" \
      "${XDG_CONFIG_HOME:-$HOME/.config}/chromium/NativeMessagingHosts/com.openai.codexextension.json"; do
      if [[ -f "$f" ]]; then
        echo "  [FOUND] $f"
        cat "$f"
      else
        echo "  [MISSING] $f"
      fi
    done
    echo ""
    echo "=== Bundled binaries test ==="
    LD_LIBRARY_PATH="$COMPAT_LIB${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" "$APP_DIR/resources/codex" --version || true
    LD_LIBRARY_PATH="$COMPAT_LIB${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" "$APP_DIR/resources/node" -v || true
    exit 0
    ;;
esac

# Inject glibc-2.28-compatible shared libraries (libstdc++.so.6, libgcc_s.so.1, libcrypto.so.3, libtss2-*.so.0)
if [[ "${CODEX_NO_COMPAT_LIB:-0}" != "1" ]] && [[ -d "$COMPAT_LIB" ]]; then
  export LD_LIBRARY_PATH="$COMPAT_LIB${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi

# Auto-register official Chrome plugin Native Messaging Host & ~/.codex/config.toml on first run
# (or whenever APP_DIR / extension-host target changes)
if [[ -x "$SETUP_SCRIPT" ]] && [[ "${CODEX_SKIP_AUTO_SETUP:-0}" != "1" ]]; then
  bash "$SETUP_SCRIPT" --app-dir "$APP_DIR" --quiet || true
fi

EXTRA_FLAGS=()

# Wayland opt-in
if [[ "${CODEX_USE_WAYLAND:-0}" == "1" ]]; then
  EXTRA_FLAGS+=(--ozone-platform=wayland)
fi

# Auto-detect sandbox support on older glibc 2.28 kernels (Debian 10 / Kylin V10 / UOS 20 often disable unprivileged userns)
NEED_NO_SANDBOX=0
if [[ "${CODEX_DISABLE_SANDBOX:-0}" == "1" ]]; then
  NEED_NO_SANDBOX=1
elif [[ -f /proc/sys/kernel/unprivileged_userns_clone ]]; then
  if [[ "$(cat /proc/sys/kernel/unprivileged_userns_clone 2>/dev/null || echo 1)" == "0" ]]; then
    NEED_NO_SANDBOX=1
  fi
fi

# Also check if chrome-sandbox exists and is SUID root; if not and userns is restricted, fall back gracefully
if [[ "$NEED_NO_SANDBOX" == "1" ]]; then
  EXTRA_FLAGS+=(--no-sandbox)
fi

exec "$APP_DIR/ChatGPT" "${EXTRA_FLAGS[@]}" "$@"
