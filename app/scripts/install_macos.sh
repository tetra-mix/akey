#!/bin/sh
# AKey アプリをビルドして /Applications/AKey.app に入れる
#   app/scripts/install_macos.sh
#
# - いまの Xcode の lipo では flutter build macos --release のユニバーサルビルドが通らないため、
#   この Mac のアーキテクチャだけで xcodebuild する
# - 開発用の証明書（Apple Development）があればそれで署名し直す。アドホック署名のままだと、
#   入れ直すたびにアクセシビリティなどの許可が外れる
set -eu
cd "$(dirname "$0")/.."
ARCH=$(uname -m)

flutter build macos --release --config-only >/dev/null
(cd macos && xcodebuild -workspace Runner.xcworkspace -scheme Runner -configuration Release \
  -derivedDataPath ../build/macos ARCHS="$ARCH" ONLY_ACTIVE_ARCH=YES build -quiet)
APP=build/macos/Build/Products/Release/AKey.app

ID=$(security find-identity -v -p codesigning | awk '/Apple Development/ { print $2; exit }')
if [ -n "$ID" ]; then
  for f in "$APP"/Contents/Frameworks/*; do codesign --force --sign "$ID" --timestamp=none "$f" >/dev/null 2>&1; done
  codesign --force --sign "$ID" --timestamp=none --entitlements macos/Runner/Release.entitlements "$APP" >/dev/null 2>&1
  echo "署名: Apple Development"
else
  echo "署名: アドホック（入れ直すとアクセシビリティの許可をやり直す必要があります）"
fi

# 動いていれば終了してから入れ替える
osascript -e 'tell application id "dev.akey.akeyCompanion" to quit' >/dev/null 2>&1 || true
sleep 1
rm -rf /Applications/AKey.app
ditto "$APP" /Applications/AKey.app
echo "インストール: /Applications/AKey.app"
open /Applications/AKey.app
