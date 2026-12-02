#!/usr/bin/env bash
# Runs inside almalinux:8 (ARM64, glibc 2.28) to build/extract all missing
# shared libraries required by OpenAI Codex/ChatGPT Desktop on glibc 2.28 systems:
#   - libstdc++.so.6 (>= GLIBCXX_3.4.26, built on glibc 2.17 sysroot via conda-forge)
#   - libgcc_s.so.1 (built on glibc 2.17 sysroot via conda-forge)
#   - libcrypto.so.3 & libssl.so.3 (OpenSSL 3.5.9, built on glibc 2.17 sysroot via conda-forge)
#   - libtss2-esys.so.0, libtss2-mu.so.0, libtss2-tcti-device.so.0 (+ internal deps)
#     compiled natively from tpm2-tss 4.0.1 inside AlmaLinux 8 (glibc 2.28)
set -euo pipefail

OUT_DIR="${1:?Usage: $0 <output-dir>}"
mkdir -p "$OUT_DIR"

WORK_DIR="/tmp/compat-build"
rm -rf "$WORK_DIR"
mkdir -p "$WORK_DIR/conda" "$WORK_DIR/ossl-prefix" "$WORK_DIR/tss-prefix"

echo "=== Environment check ==="
uname -a
ldd --version | sed -n '1p'

echo "=== Installing build dependencies in AlmaLinux 8 ==="
dnf install -y --setopt=install_weak_deps=False \
  gcc make pkgconfig curl tar gzip xz zstd unzip python3 binutils findutils diffutils

# Verified conda-forge linux-aarch64 packages (all compiled against glibc 2.17 sysroot)
LIBSTDCXX_URL="https://conda.anaconda.org/conda-forge/linux-aarch64/libstdcxx-14.4.0-hef695bb_7.conda"
LIBGCC_URL="https://conda.anaconda.org/conda-forge/linux-aarch64/libgcc-14.4.0-hd845b83_7.conda"
OPENSSL_URL="https://conda.anaconda.org/conda-forge/linux-aarch64/openssl-3.5.9-he6ad1d5_0.conda"
TPM2_TSS_VER="4.0.1"
TPM2_TSS_URL="https://github.com/tpm2-software/tpm2-tss/releases/download/${TPM2_TSS_VER}/tpm2-tss-${TPM2_TSS_VER}.tar.gz"

extract_conda() {
  local url="$1"
  local dest="$2"
  local archive="$WORK_DIR/conda/$(basename "$url")"
  echo "Downloading $url"
  curl -fL --retry 3 --retry-delay 5 "$url" -o "$archive"
  mkdir -p "$dest"
  local tmp_extract="$WORK_DIR/conda/tmp_$(basename "$url" .conda)"
  rm -rf "$tmp_extract"
  mkdir -p "$tmp_extract"
  unzip -q "$archive" -d "$tmp_extract"
  local pkg_zst
  pkg_zst=$(find "$tmp_extract" -maxdepth 1 -name 'pkg-*.tar.zst' | head -n 1)
  if [[ -z "$pkg_zst" ]]; then
    echo "ERROR: No pkg-*.tar.zst found in $archive" >&2
    exit 1
  fi
  zstd -dc "$pkg_zst" | tar -xf - -C "$dest"
}

echo "=== Extracting conda-forge glibc-2.17-compatible libstdc++, libgcc_s, OpenSSL 3 ==="
extract_conda "$LIBSTDCXX_URL" "$WORK_DIR/libstdcxx"
extract_conda "$LIBGCC_URL" "$WORK_DIR/libgcc"
extract_conda "$OPENSSL_URL" "$WORK_DIR/ossl-prefix"

cp -a "$WORK_DIR/libstdcxx/lib"/libstdc++.so* "$OUT_DIR/"
cp -a "$WORK_DIR/libgcc/lib"/libgcc_s.so* "$OUT_DIR/"
cp -a "$WORK_DIR/ossl-prefix/lib"/libcrypto.so* "$OUT_DIR/"
cp -a "$WORK_DIR/ossl-prefix/lib"/libssl.so* "$OUT_DIR/"

# Fix pkg-config prefix inside extracted conda OpenSSL so tpm2-tss finds headers & libs cleanly
for pc in "$WORK_DIR/ossl-prefix/lib/pkgconfig"/*.pc; do
  if [[ -f "$pc" ]]; then
    sed -i "s|^prefix=.*|prefix=$WORK_DIR/ossl-prefix|" "$pc"
  fi
done

echo "=== Building tpm2-tss ${TPM2_TSS_VER} against OpenSSL 3 on glibc 2.28 ==="
curl -fL --retry 3 --retry-delay 5 "$TPM2_TSS_URL" -o "$WORK_DIR/tpm2-tss.tar.gz"
tar -xzf "$WORK_DIR/tpm2-tss.tar.gz" -C "$WORK_DIR"
cd "$WORK_DIR/tpm2-tss-${TPM2_TSS_VER}"

export PKG_CONFIG_PATH="$WORK_DIR/ossl-prefix/lib/pkgconfig"
export CPPFLAGS="-I$WORK_DIR/ossl-prefix/include"
export LDFLAGS="-L$WORK_DIR/ossl-prefix/lib -Wl,-rpath,\$ORIGIN"
export LD_LIBRARY_PATH="$WORK_DIR/ossl-prefix/lib"

./configure \
  --prefix="$WORK_DIR/tss-prefix" \
  --with-crypto=ossl \
  --enable-esys \
  --enable-tcti-device \
  --disable-fapi \
  --disable-policy \
  --disable-doxygen-doc \
  --disable-unit \
  --disable-integration \
  --disable-tcti-mssim \
  --disable-tcti-swtpm \
  --disable-tcti-cmd \
  --disable-tcti-pcap \
  --disable-tcti-libtpms \
  --disable-tcti-spi-helper \
  --disable-tcti-spi-lt2go \
  --disable-tcti-spi-ftdi \
  --disable-tcti-i2c-helper \
  --disable-tcti-i2c-ftdi \
  --disable-tcti-tbs

make -j"$(nproc)"
make install

cp -a "$WORK_DIR/tss-prefix/lib"/libtss2-esys.so* "$OUT_DIR/"
cp -a "$WORK_DIR/tss-prefix/lib"/libtss2-mu.so* "$OUT_DIR/"
cp -a "$WORK_DIR/tss-prefix/lib"/libtss2-sys.so* "$OUT_DIR/"
cp -a "$WORK_DIR/tss-prefix/lib"/libtss2-rc.so* "$OUT_DIR/"
cp -a "$WORK_DIR/tss-prefix/lib"/libtss2-tcti-device.so* "$OUT_DIR/"
cp -a "$WORK_DIR/tss-prefix/lib"/libtss2-tctildr.so* "$OUT_DIR/"

# Remove static/libtool/unversioned dev files (e.g. libgcc_s.so GNU ld script) not needed at runtime
rm -f "$OUT_DIR"/*.a "$OUT_DIR"/*.la "$OUT_DIR"/*.so

echo "=== Auditing every compat-lib binary for GLIBC <= 2.28 ==="
python3 - "$OUT_DIR" <<'PYEOF'
import os, re, subprocess, sys

out_dir = sys.argv[1]
bad = []
for fn in sorted(os.listdir(out_dir)):
    p = os.path.join(out_dir, fn)
    if os.path.islink(p) or not os.path.isfile(p):
        continue
    with open(p, "rb") as f:
        if f.read(4) != b"\x7fELF":
            continue
    out = subprocess.check_output(["readelf", "-V", p]).decode("utf-8", errors="replace")
    vers = sorted(set(re.findall(r"GLIBC_(\d+\.\d+(?:\.\d+)?)", out)), key=lambda s: tuple(map(int, s.split("."))))
    gt228 = [v for v in vers if tuple(map(int, v.split("."))) > (2, 28)]
    max_v = vers[-1] if vers else "none"
    print(f"  {fn}: max_GLIBC={max_v}  gt228={gt228}")
    if gt228:
        bad.append((fn, gt228))

if bad:
    print(f"ERROR: Libraries exceeding GLIBC 2.28: {bad}", file=sys.stderr)
    sys.exit(1)
print("OK: All compat-lib shared libraries are <= GLIBC 2.28!")
PYEOF

echo "=== compat-lib directory contents ==="
ls -lh "$OUT_DIR"
