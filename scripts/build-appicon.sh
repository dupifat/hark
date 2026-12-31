#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
MASTER_IMG="${ROOT_DIR}/Sources/Hark/Resources/AppIcon-master.jpg"
ASSETS_DIR="${ROOT_DIR}/Sources/Hark/Resources/Assets.xcassets"
ICONSET_DIR="${ASSETS_DIR}/AppIcon.appiconset"

if [[ ! -f "${MASTER_IMG}" ]]; then
  echo "error: master icon image not found at ${MASTER_IMG}" >&2
  exit 1
fi

rm -rf "${ASSETS_DIR}"
mkdir -p "${ICONSET_DIR}"

cat > "${ASSETS_DIR}/Contents.json" <<'EOF'
{
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
EOF

# Generate all standard macOS AppIcon sizes using macOS sips (full-bleed for macOS 26 Liquid Glass masking).
SIZES=(16 32 64 128 256 512 1024)
for px in "${SIZES[@]}"; do
  sips -s format png -z "${px}" "${px}" "${MASTER_IMG}" --out "${ICONSET_DIR}/icon_${px}.png" >/dev/null
done

cat > "${ICONSET_DIR}/Contents.json" <<'EOF'
{
  "images" : [
    { "filename" : "icon_16.png",   "idiom" : "mac", "scale" : "1x", "size" : "16x16" },
    { "filename" : "icon_32.png",   "idiom" : "mac", "scale" : "2x", "size" : "16x16" },
    { "filename" : "icon_32.png",   "idiom" : "mac", "scale" : "1x", "size" : "32x32" },
    { "filename" : "icon_64.png",   "idiom" : "mac", "scale" : "2x", "size" : "32x32" },
    { "filename" : "icon_128.png",  "idiom" : "mac", "scale" : "1x", "size" : "128x128" },
    { "filename" : "icon_256.png",  "idiom" : "mac", "scale" : "2x", "size" : "128x128" },
    { "filename" : "icon_256.png",  "idiom" : "mac", "scale" : "1x", "size" : "256x256" },
    { "filename" : "icon_512.png",  "idiom" : "mac", "scale" : "2x", "size" : "256x256" },
    { "filename" : "icon_512.png",  "idiom" : "mac", "scale" : "1x", "size" : "512x512" },
    { "filename" : "icon_1024.png", "idiom" : "mac", "scale" : "2x", "size" : "512x512" }
  ],
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
EOF

echo "==> Generated ${ICONSET_DIR}"
