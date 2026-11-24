#!/bin/bash
# Build GlassLab.app (ad-hoc signed). No private-framework linking needed: renders via Icon Composer's ictool.
set -e
cd "$(dirname "$0")"
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
APP=build/GlassLab.app
rm -rf build; mkdir -p $APP/Contents/MacOS build
clang -c -fobjc-arc -Wno-nullability-completeness catch.m -o build/catch.o
swiftc -O -import-objc-header catch.h main.swift build/catch.o -o $APP/Contents/MacOS/GlassLab
cat > $APP/Contents/Info.plist <<P
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>GlassLab</string><key>CFBundleIdentifier</key><string>local.glasslab</string>
<key>CFBundleName</key><string>GlassLab</string><key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>14.0</string><key>NSHighResolutionCapable</key><true/></dict></plist>
P
codesign --force --sign - $APP
echo built $APP
