#!/bin/sh
# デバッグビルドを、この Mac の Apple Development 証明書で署名し直す。
# 既定のアドホック署名だとビルドのたびに別アプリ扱いになり、アクセシビリティの許可が外れるため。
#   使い方: flutter build macos --debug && ./tool/sign_debug.sh
set -eu
cd "$(dirname "$0")/.."
APP=build/macos/Build/Products/Debug/akey_companion.app
IDENTITY=${AKEY_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development:[^"]*\)".*/\1/p' | head -1)}
if [ -z "$IDENTITY" ]; then
  echo "Apple Development の証明書が見つかりません（Xcode → Settings → Accounts で作成できます）" >&2
  exit 1
fi
codesign --force --deep --options runtime --sign "$IDENTITY" \
  --entitlements macos/Runner/DebugProfile.entitlements "$APP"
echo "署名しました: $IDENTITY"
