#!/bin/bash
# Build MacAgentQuota.app using macOS Command Line Tools (no Xcode required).
set -e
cd "$(dirname "$0")"

APP="build/MacAgentQuota.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

compiler="$(command -v swiftc)"
if [ "$compiler" = /usr/bin/swiftc ]; then
  compiler="$(xcrun --find swiftc)"
fi
toolchain="${compiler%/usr/bin/swiftc}"
swift_flags=(-O -swift-version 5 -module-cache-path "$PWD/build/module-cache")

sdk="$toolchain/SDKs/MacOSX.sdk"
if [ -z "${SDKROOT:-}" ] && [ -d "$sdk" ]; then
  swift_flags+=(-sdk "$(cd "$sdk" && pwd -P)")
fi

# Workaround for Command Line Tools shipping duplicate SwiftBridging modulemaps.
include_dir="$toolchain/usr/include/swift"
legacy_map="$include_dir/module.modulemap"
bridging_map="$include_dir/bridging.modulemap"
if [ -f "$legacy_map" ] && [ -f "$bridging_map" ] &&
   grep -q '^module SwiftBridging {' "$bridging_map" &&
   diff -I 'Copyright' "$legacy_map" "$bridging_map" >/dev/null; then
  compat_dir="$PWD/build/swift-compat"
  mkdir -p "$compat_dir"
  empty_map="$compat_dir/empty.modulemap"
  overlay="$compat_dir/overlay.yaml"
  : > "$empty_map"
  /usr/bin/python3 - "$legacy_map" "$empty_map" > "$overlay" <<'PY'
import json
import sys

legacy_map, replacement = sys.argv[1:]
json.dump({
    "version": 0,
    "use-external-names": False,
    "roots": [{"type": "file", "name": legacy_map, "external-contents": replacement}],
}, sys.stdout)
PY
  swift_flags+=(-vfsoverlay "$overlay" -Xcc -ivfsoverlay -Xcc "$overlay")
fi

cp Info.plist "$APP/Contents/"
if [ -f Assets/AppIcon.icns ]; then
  cp Assets/AppIcon.icns "$APP/Contents/Resources/"
fi
cp scripts/common.py scripts/fetcher.py "$APP/Contents/Resources/"
"$compiler" "${swift_flags[@]}" Sources/main.swift -o "$APP/Contents/MacOS/MacAgentQuota"
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "Build complete: $APP"
