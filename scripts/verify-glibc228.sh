#!/usr/bin/env bash
# Runs inside a REAL AlmaLinux 8 (ARM64, glibc 2.28) container to verify:
#   1. Zero ELF binaries or bundled compat-lib/*.so* require GLIBC > 2.28
#   2. Every key binary & native .node addon resolves all symbols cleanly under glibc 2.28
#   3. codex, node, cua_node/bin/node, rg, extension-host, and native .node addons actually run!
#   4. setup-plugins-and-mcp.sh registers Chrome Native Messaging Host & ~/.codex/config.toml cleanly
set -euo pipefail

DIST_DIR="${1:?Usage: $0 <dist-dir>}"
TARBALL="$(find "$DIST_DIR" -maxdepth 1 -name 'codex-desktop-*-linux-arm64-glibc228.tar.gz' | head -n 1)"
if [[ -z "$TARBALL" ]]; then
  echo "ERROR: Portable tarball not found in $DIST_DIR" >&2
  exit 1
fi

echo "=== Target Verification Environment ==="
uname -a
ldd --version | sed -n '1p'

echo "=== Installing standard desktop runtime libs available on AlmaLinux 8 (glibc 2.28) ==="
dnf install -y --setopt=install_weak_deps=False \
  tar gzip python3 binutils \
  gtk3 nss nspr alsa-lib atk at-spi2-atk cups-libs dbus-libs expat \
  libX11 libXcomposite libXdamage libXext libXfixes libXrandr libxcb \
  libxkbcommon mesa-libgbm cairo pango gdk-pixbuf2 libusbx systemd-libs

WORK="/tmp/verify-codex"
rm -rf "$WORK"
mkdir -p "$WORK"
tar -xzf "$TARBALL" -C "$WORK"

PKG_DIR="$(find "$WORK" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
APP_DIR="$PKG_DIR/app"
COMPAT_LIB="$APP_DIR/compat-lib"

echo "=== 1. Auditing EVERY ELF file in package for GLIBC <= 2.28 ==="
python3 - "$APP_DIR" <<'PYEOF'
import os, re, subprocess, sys

app_dir = sys.argv[1]
elf_count = 0
failures = []
for root, _, files in os.walk(app_dir):
    for fn in sorted(files):
        p = os.path.join(root, fn)
        if os.path.islink(p) or not os.path.isfile(p):
            continue
        with open(p, "rb") as f:
            if f.read(4) != b"\x7fELF":
                continue
        elf_count += 1
        out = subprocess.check_output(["readelf", "-V", p]).decode("utf-8", errors="replace")
        vers = sorted(set(re.findall(r"GLIBC_(\d+\.\d+(?:\.\d+)?)", out)), key=lambda s: tuple(map(int, s.split("."))))
        gt228 = [v for v in vers if tuple(map(int, v.split("."))) > (2, 28)]
        if gt228:
            failures.append((os.path.relpath(p, app_dir), gt228))

print(f"Audited {elf_count} ELF files.")
if failures:
    for rel, vers in failures:
        print(f"  FAIL: {rel} requires {vers}", file=sys.stderr)
    sys.exit(1)
print("PASS: All ELF files require GLIBC <= 2.28!")
PYEOF

echo "=== 2. Checking ldd resolution under glibc 2.28 with compat-lib ==="
export LD_LIBRARY_PATH="$COMPAT_LIB"

check_ldd() {
  local bin="$1"
  echo "  ldd $bin"
  local out
  out="$(ldd "$bin" 2>&1)"
  if echo "$out" | grep -E "not found|version \`GLIBC|version \`GLIBCXX|version \`OPENSSL"; then
    echo "FAIL: Missing dependency or symbol version for $bin:" >&2
    echo "$out" >&2
    exit 1
  fi
}

check_ldd "$APP_DIR/ChatGPT"
check_ldd "$APP_DIR/resources/node"
check_ldd "$APP_DIR/resources/cua_node/bin/node"
check_ldd "$APP_DIR/resources/rg"
check_ldd "$APP_DIR/resources/plugins/openai-bundled/plugins/chrome/extension-host/linux/arm64/extension-host"
check_ldd "$APP_DIR/resources/native/hid-topology-watcher.node"
check_ldd "$APP_DIR/resources/native/shared-texture.node"
check_ldd "$APP_DIR/resources/native/remote-control-device-key.node"
check_ldd "$APP_DIR/resources/app.asar.unpacked/node_modules/better-sqlite3/build/Release/better_sqlite3.node"
check_ldd "$APP_DIR/resources/app.asar.unpacked/node_modules/node-pty/build/Release/pty.node"
check_ldd "$APP_DIR/resources/app.asar.unpacked/node_modules/@parcel/watcher-linux-arm64-glibc/watcher.node"

echo "=== 3. Executing bundled binaries & loading native addons under glibc 2.28 ==="
"$APP_DIR/resources/codex" --version
"$APP_DIR/resources/node" -v
"$APP_DIR/resources/cua_node/bin/node" -v
"$APP_DIR/resources/rg" --version | sed -n '1p'

# Verify the 3 critical native addons dlopen cleanly without GLIBCXX_3.4.26 / OPENSSL_3.0.0 / libtss2 errors
"$APP_DIR/resources/node" -e '
const addons = [
  process.argv[1] + "/resources/native/hid-topology-watcher.node",
  process.argv[1] + "/resources/native/shared-texture.node",
  process.argv[1] + "/resources/native/remote-control-device-key.node",
];
for (const p of addons) {
  const m = { exports: {} };
  try {
    process.dlopen(m, p);
    console.log("  [OK] dlopen:", p);
  } catch (err) {
    // N-API / Electron ABI mismatch errors are expected outside Electron runtime,
    // but ANY shared-library / GLIBC / GLIBCXX / libcrypto / libtss2 error is fatal!
    const msg = String(err && err.message || err);
    if (/GLIBC|GLIBCXX|OPENSSL|cannot open shared object|libstdc\+\+|libcrypto|libtss2/.test(msg)) {
      console.error("  [FAIL] dynamic linker error loading", p, ":", msg);
      process.exit(1);
    }
    console.log("  [OK] dynamic links resolved (non-linker note):", p, "->", msg.slice(0, 100));
  }
}
' "$APP_DIR"

echo "=== 4. Verifying Chrome Plugin, Native Messaging Host & MCP auto-setup ==="
export HOME="/tmp/verify-home"
rm -rf "$HOME"
mkdir -p "$HOME"
bash "$APP_DIR/setup-plugins-and-mcp.sh" --app-dir "$APP_DIR" --with-devtools-mcp
cat "$HOME/.codex/config.toml"
cat "$HOME/.config/google-chrome/NativeMessagingHosts/com.openai.codexextension.json"

echo "=== ALL GLIBC 2.28 ARM64 VERIFICATION CHECKS PASSED ==="
