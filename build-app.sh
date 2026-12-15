#!/bin/bash
set -eu
cd "$(dirname "$0")"
name="Time Machine Optimizer"
app=".build/$name.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
export MACOSX_DEPLOYMENT_TARGET=14.0
xcrun swiftc -module-cache-path .build/modules App/*.swift -o "$app/Contents/MacOS/Optimizer"
cp timemachine-exclusions.sh LICENSE "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Time Machine Optimizer</string>
<key>CFBundleExecutable</key><string>Optimizer</string>
<key>CFBundleIdentifier</key><string>io.github.tks-f.TimeMachineOptimizer</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>2.0.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>ja</string><string>en</string></array>
</dict></plist>
PLIST
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "$app"
