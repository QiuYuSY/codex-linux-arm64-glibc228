#!/usr/bin/env python3
"""
Download the official OpenAI Codex/ChatGPT Chrome extension CRX from Google's
update endpoint, verify its CRX3 RSA public key against the expected Extension ID,
and generate an unpacked ZIP with the original public key injected into manifest.json
so Chrome assigns the exact same Extension ID when loaded unpacked.
"""
import argparse
import base64
import hashlib
import json
import os
import shutil
import struct
import urllib.request
import zipfile


def parse_varint(data: bytes, pos: int):
    result = 0
    shift = 0
    while True:
        b = data[pos]
        pos += 1
        result |= (b & 0x7F) << shift
        if not (b & 0x80):
            return result, pos
        shift += 7


def parse_crx3_public_keys(header_bytes: bytes):
    keys = []
    pos = 0
    end = len(header_bytes)
    while pos < end:
        tag, pos = parse_varint(header_bytes, pos)
        field_num = tag >> 3
        wire_type = tag & 0x7
        if wire_type == 2:
            length, pos = parse_varint(header_bytes, pos)
            payload = header_bytes[pos : pos + length]
            pos += length
            if field_num in (2, 3):
                p2 = 0
                while p2 < len(payload):
                    t2, p2 = parse_varint(payload, p2)
                    fn2 = t2 >> 3
                    wt2 = t2 & 0x7
                    if wt2 == 2:
                        l2, p2 = parse_varint(payload, p2)
                        val = payload[p2 : p2 + l2]
                        p2 += l2
                        if fn2 == 1:
                            keys.append((field_num, val))
                    elif wt2 == 0:
                        _, p2 = parse_varint(payload, p2)
                    else:
                        break
        elif wire_type == 0:
            _, pos = parse_varint(header_bytes, pos)
        else:
            break
    return keys


def pubkey_to_ext_id(pubkey_bytes: bytes) -> str:
    digest = hashlib.sha256(pubkey_bytes).digest()[:16]
    return "".join(chr(ord("a") + (b >> 4)) + chr(ord("a") + (b & 0xF)) for b in digest)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--id", default="hehggadaopoacecdllhhajmbjkdcmajg", help="Chrome extension ID")
    parser.add_argument("--out-dir", required=True, help="Output directory")
    parser.add_argument("--prodversion", default="131.0.6778.204", help="Chrome prodversion query param")
    args = parser.parse_args()

    os.makedirs(args.out_dir, exist_ok=True)
    url = (
        "https://clients2.google.com/service/update2/crx"
        f"?response=redirect&prodversion={args.prodversion}&acceptformat=crx2,crx3"
        f"&x=id%3D{args.id}%26uc"
    )
    print(f"Downloading CRX from: {url}")
    req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"})
    with urllib.request.urlopen(req, timeout=120) as resp:
        data = resp.read()

    if data[:4] != b"Cr24":
        raise SystemExit(f"Unexpected CRX magic: {data[:4]!r}")

    crx_ver = struct.unpack("<I", data[4:8])[0]
    matched_key = None
    if crx_ver == 3:
        header_len = struct.unpack("<I", data[8:12])[0]
        header_bytes = data[12 : 12 + header_len]
        zip_offset = 12 + header_len
        for _, pk in parse_crx3_public_keys(header_bytes):
            if pubkey_to_ext_id(pk) == args.id:
                matched_key = pk
                break
    elif crx_ver == 2:
        pk_len, sig_len = struct.unpack("<II", data[8:16])
        pk = data[16 : 16 + pk_len]
        zip_offset = 16 + pk_len + sig_len
        if pubkey_to_ext_id(pk) == args.id:
            matched_key = pk
    else:
        raise SystemExit(f"Unsupported CRX version: {crx_ver}")

    if matched_key is None:
        raise SystemExit(f"Could not find public key matching extension ID {args.id}")

    raw_zip = os.path.join(args.out_dir, "_raw.zip")
    unpacked_dir = os.path.join(args.out_dir, "unpacked")
    if os.path.exists(unpacked_dir):
        shutil.rmtree(unpacked_dir)
    os.makedirs(unpacked_dir, exist_ok=True)

    with open(raw_zip, "wb") as f:
        f.write(data[zip_offset:])
    with zipfile.ZipFile(raw_zip, "r") as zf:
        zf.extractall(unpacked_dir)
    os.remove(raw_zip)

    manifest_path = os.path.join(unpacked_dir, "manifest.json")
    with open(manifest_path, "r", encoding="utf-8") as f:
        manifest = json.load(f)

    manifest["key"] = base64.b64encode(matched_key).decode("ascii")
    with open(manifest_path, "w", encoding="utf-8") as f:
        json.dump(manifest, f, indent=2, ensure_ascii=False)
        f.write("\n")

    ext_version = manifest["version"]
    crx_out = os.path.join(args.out_dir, f"codex-chrome-extension-{ext_version}.crx")
    zip_out = os.path.join(args.out_dir, f"codex-chrome-extension-{ext_version}-unpacked.zip")

    with open(crx_out, "wb") as f:
        f.write(data)

    with zipfile.ZipFile(zip_out, "w", zipfile.ZIP_DEFLATED) as zf:
        for root, _, files in os.walk(unpacked_dir):
            for fn in sorted(files):
                full = os.path.join(root, fn)
                rel = os.path.relpath(full, unpacked_dir)
                zf.write(full, rel)

    meta = {
        "extension_id": args.id,
        "name": manifest.get("name"),
        "version": ext_version,
        "crx_file": os.path.basename(crx_out),
        "unpacked_zip": os.path.basename(zip_out),
    }
    with open(os.path.join(args.out_dir, "metadata.json"), "w", encoding="utf-8") as f:
        json.dump(meta, f, indent=2)
        f.write("\n")

    print(f"Prepared Chrome extension v{ext_version} (ID: {args.id})")
    print(f"  CRX: {crx_out}")
    print(f"  ZIP: {zip_out}")


if __name__ == "__main__":
    main()
