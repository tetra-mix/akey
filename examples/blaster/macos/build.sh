#!/bin/sh
# AKEY BLASTER の Mac アプリを作る
#   ./build.sh            # build/AKEY BLASTER.app を作る
#   ./build.sh --install  # 作って /Applications に入れる
set -eu
cd "$(dirname "$0")"
APP="build/AKEY BLASTER.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build

swiftc -O -swift-version 5 main.swift -o "$APP/Contents/MacOS/AKEYBlaster" -framework Cocoa -framework WebKit
cp Info.plist "$APP/Contents/Info.plist"
cp ../index.html ../game.js "$APP/Contents/Resources/"

# アイコン
if [ ! -f build/AppIcon.icns ] || [ make_icon.swift -nt build/AppIcon.icns ]; then
  swift make_icon.swift build/icon.png
  rm -rf build/AppIcon.iconset && mkdir build/AppIcon.iconset
  for s in 16 32 128 256 512; do
    sips -z $s $s build/icon.png --out "build/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
    d=$((s * 2))
    sips -z $d $d build/icon.png --out "build/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

codesign --force --sign - "$APP" >/dev/null 2>&1
echo "作成: $APP"

if [ "${1:-}" = "--install" ]; then
  osascript -e 'tell application id "dev.akey.blaster" to quit' >/dev/null 2>&1 || true
  rm -rf "/Applications/AKEY BLASTER.app"
  cp -R "$APP" /Applications/
  echo "インストール: /Applications/AKEY BLASTER.app"
fi
