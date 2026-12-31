#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
MANIFEST="${ROOT_DIR}/Sources/Hark/Resources/models-manifest.json"
CACHE_DIR="${HARK_MODELS_CACHE_DIR:-${ROOT_DIR}/build/models-cache}"
LOCAL_VENDOR_MODELS="${ROOT_DIR}/vendor/tinyasr/models"
OUT_DIR="${ROOT_DIR}/Sources/Hark/Resources/Models"

mkdir -p "${CACHE_DIR}" "${OUT_DIR}"

python3 - "${MANIFEST}" "${CACHE_DIR}" "${LOCAL_VENDOR_MODELS}" "${OUT_DIR}" <<'PY'
import gzip
import hashlib
import json
import os
import shutil
import subprocess
import sys

manifest_path, cache_dir, vendor_models_dir, out_dir = sys.argv[1:5]

with open(manifest_path, "r", encoding="utf-8") as f:
    manifest = json.load(f)

base_url = manifest["baseURL"]
items = [m for m in manifest["auxModels"] if m.get("bundled")] + [
    p for p in manifest["packs"] if p.get("bundled")
]


def sha256_file(path: str) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


for item in items:
    gz_name = item["filename"]
    out_name = item["uncompressedFilename"]
    expected_sha = item["sha256"]

    cached_gz = os.path.join(cache_dir, gz_name)
    vendor_gz = os.path.join(vendor_models_dir, gz_name)
    out_path = os.path.join(out_dir, out_name)

    source_gz = None
    if os.path.isfile(cached_gz) and sha256_file(cached_gz) == expected_sha:
        source_gz = cached_gz
        print(f"==> Cache hit: {gz_name}")
    elif os.path.isfile(vendor_gz) and sha256_file(vendor_gz) == expected_sha:
        shutil.copy2(vendor_gz, cached_gz)
        source_gz = cached_gz
        print(f"==> Copied from vendor/tinyasr/models: {gz_name}")
    else:
        url = base_url + gz_name
        tmp_gz = cached_gz + ".tmp"
        print(f"==> Downloading {url}")
        subprocess.run(
            [
                "curl",
                "-fSL",
                "--retry", "3",
                "--retry-delay", "2",
                "-A", "hark-build/1.0",
                "-o", tmp_gz,
                url,
            ],
            check=True,
        )
        actual_sha = sha256_file(tmp_gz)
        if actual_sha != expected_sha:
            os.remove(tmp_gz)
            raise SystemExit(
                f"SHA-256 mismatch for {gz_name}: expected {expected_sha}, got {actual_sha}"
            )
        os.replace(tmp_gz, cached_gz)
        source_gz = cached_gz

    tmp_out = out_path + ".tmp"
    print(f"==> Decompressing {gz_name} -> {out_name}")
    with gzip.open(source_gz, "rb") as src, open(tmp_out, "wb") as dst:
        shutil.copyfileobj(src, dst, length=1024 * 1024)
    os.replace(tmp_out, out_path)

print("==> All bundled models verified and decompressed.")
PY
