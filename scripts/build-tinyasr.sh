#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TINYASR_DIR="${ROOT_DIR}/vendor/tinyasr"
OUT_XCFRAMEWORK="${ROOT_DIR}/Packages/TinyASRKit/TinyASR.xcframework"
STAGE_DIR="${ROOT_DIR}/build/tinyasr-stage"

TARGET="${TINYASR_RUST_TARGET:-aarch64-apple-darwin}"

if [[ ! -f "${TINYASR_DIR}/Cargo.toml" ]]; then
  echo "error: vendor/tinyasr is missing. Run 'git submodule update --init' first." >&2
  exit 1
fi

echo "==> Building tinyasr (${TARGET}, release, c-api)"
rustup target add "${TARGET}" >/dev/null 2>&1 || true

cargo build \
  --manifest-path "${TINYASR_DIR}/Cargo.toml" \
  --release \
  --target "${TARGET}" \
  --features c-api

LIB_PATH="${TINYASR_DIR}/target/${TARGET}/release/libtinyasr.a"
if [[ ! -f "${LIB_PATH}" ]]; then
  echo "error: expected static library at ${LIB_PATH}" >&2
  exit 1
fi

echo "==> Staging headers and modulemap"
rm -rf "${STAGE_DIR}" "${OUT_XCFRAMEWORK}"
mkdir -p "${STAGE_DIR}/headers"

cp "${TINYASR_DIR}/include/tinyasr.h" "${STAGE_DIR}/headers/tinyasr.h"
cp "${TINYASR_DIR}/include/tinylid.h" "${STAGE_DIR}/headers/tinylid.h"

cat > "${STAGE_DIR}/headers/module.modulemap" <<'EOF'
module CTinyASR {
    header "tinyasr.h"
    header "tinylid.h"
    export *
}
EOF

echo "==> Creating TinyASR.xcframework"
xcodebuild -create-xcframework \
  -library "${LIB_PATH}" \
  -headers "${STAGE_DIR}/headers" \
  -output "${OUT_XCFRAMEWORK}"

echo "==> Built ${OUT_XCFRAMEWORK}"
