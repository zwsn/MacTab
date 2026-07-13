#!/bin/bash
# 编译 Release 版 MacTab 并打包为 DMG,输出到 build/MacTab_{版本号}.dmg
set -euo pipefail
cd "$(dirname "$0")/.."

echo "==> 编译 Release…"
xcodebuild -project MacTab.xcodeproj -scheme MacTab -configuration Release \
    -derivedDataPath build build 2>/dev/null | tail -2

APP="build/Build/Products/Release/MacTab.app"
[ -d "$APP" ] || { echo "错误:未找到 $APP"; exit 1; }

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
DMG="build/MacTab_${VERSION}.dmg"

echo "==> 打包 ${DMG} ..."
STAGING="build/dmg-staging"
rm -rf "$STAGING" && mkdir -p "$STAGING"
cp -R "$APP" "$STAGING/"
ln -s /Applications "$STAGING/Applications"

rm -f "$DMG"
hdiutil create -volname "MacTab" -srcfolder "$STAGING" -ov -format UDZO "$DMG" > /dev/null
rm -rf "$STAGING"

echo "==> 完成:$DMG"
