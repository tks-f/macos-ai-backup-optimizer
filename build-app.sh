#!/bin/bash
set -eu
cd "$(dirname "$0")"
name="TimeMachineSift"
app="${BUILD_DIR:-.build}/$name.app"
identity="-"
# Never choose a team or signing certificate implicitly.
if [ "$#" -ne 0 ]; then
  if [ "$#" -ne 2 ] || [ "$1" != "--developer-id" ] || ! [[ "$2" =~ ^[0-9A-Fa-f]{40}$ ]]; then
    echo 'Usage: build-app.sh [--developer-id SHA1_FINGERPRINT]' >&2
    exit 2
  fi
  identity=$(printf '%s' "$2" | tr 'a-f' 'A-F')
  if ! security find-identity -v -p codesigning | awk -v id="$identity" '$2 == id && $3 == "\"Developer" && $4 == "ID" && $5 == "Application:" {ok=1} END {exit !ok}'; then
    echo 'No valid Developer ID Application identity matches this fingerprint.' >&2
    exit 1
  fi
fi
helperID="io.github.tks-f.TimeMachineOptimizer.helper"
daemonDir="$app/Contents/Library/LaunchDaemons"
sign=(--force --options runtime --sign "$identity")
if [ "$identity" != "-" ]; then sign+=(--timestamp); fi
if [ "$identity" != "-" ] && [ -e "$app" ]; then
  echo 'Choose a fresh BUILD_DIR for distribution builds.' >&2
  exit 1
fi
mkdir -p "$daemonDir"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
minimum=27.2.1
target="arm64-apple-macosx$minimum"
cp Helper/daemon.plist "$daemonDir/$helperID.plist"
plutil -lint "$daemonDir/$helperID.plist"
xcrun swiftc -target "$target" -module-cache-path .build/modules App/Engine.swift App/ExclusionPolicy.swift App/HelperProtocol.swift Helper/main.swift -o "$app/Contents/MacOS/SiftHelper"
codesign "${sign[@]}" --identifier "$helperID" "$app/Contents/MacOS/SiftHelper"
xcrun swiftc -target "$target" -module-cache-path .build/modules App/*.swift -o "$app/Contents/MacOS/Optimizer"
cp timemachine-exclusions.sh LICENSE "$app/Contents/Resources/"
icons=".build/AppIcon.iconset"
mkdir -p "$icons"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" App/AppIcon.png --out "$icons/icon_${size}x${size}.png" >/dev/null
  pixels=$((size * 2))
  sips -z "$pixels" "$pixels" App/AppIcon.png --out "$icons/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$app/Contents/Resources/AppIcon.icns"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleName</key><string>TimeMachineSift</string>
<key>CFBundleDisplayName</key><string>TimeMachineSift</string>
<key>CFBundleIconFile</key><string>AppIcon.icns</string>
<key>CFBundleExecutable</key><string>Optimizer</string>
<key>CFBundleIdentifier</key><string>io.github.tks-f.TimeMachineOptimizer</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>2.0.0</string>
<key>CFBundleVersion</key><string>7</string>
<key>LSMinimumSystemVersion</key><string>$minimum</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>zh-Hans</string><string>ja</string></array>
</dict></plist>
PLIST
codesign "${sign[@]}" "$app"
codesign --verify --strict "$app/Contents/MacOS/SiftHelper"
codesign --verify --strict "$app"
minimumPlist=$(plutil -extract LSMinimumSystemVersion raw "$app/Contents/Info.plist")
for executable in Optimizer SiftHelper; do
  binary="$app/Contents/MacOS/$executable"
  archs=$(xcrun lipo -archs "$binary")
  minos=$(xcrun otool -l "$binary" | awk '$1 == "minos" {print $2}')
  echo "$executable: $archs macOS $minos"
  [ "$archs" = arm64 ] && [ "$minos" = "$minimumPlist" ] || exit 1
done
echo "$app"
