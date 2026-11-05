#!/bin/bash
# macOS 版のプロジェクトファイルを生成し、AKey に必要な設定を入れる。
#   - Bluetooth の entitlement と利用目的の説明
#   - App Sandbox を無効化（open / osascript でアプリを起動するため）
#   - ウィンドウを閉じても終了せず、BLE 接続とローカル API を維持する
#   - 最低 macOS バージョンを 12.0 に（現行 Xcode の下限。universal_ble は 10.15 以上）
#
# 使い方: app ディレクトリで  ./tool/setup_macos.sh
set -euo pipefail
cd "$(dirname "$0")/.."

if ! command -v flutter >/dev/null; then
  echo "flutter コマンドが見つかりません。Flutter SDK をインストールしてください。" >&2
  exit 1
fi

if [ ! -d macos ]; then
  echo "==> flutter create (macOS)"
  flutter create --platforms=macos --org dev.akey --project-name akey_companion .
fi

# flutter create が作るサンプルテスト（MyApp を参照する）を削除
if [ -f test/widget_test.dart ] && grep -q "MyApp" test/widget_test.dart; then
  rm test/widget_test.dart
fi

PB=/usr/libexec/PlistBuddy

plist_set() { # file key type value
  local file="$1" key="$2" type="$3" value="$4"
  if $PB -c "Print :$key" "$file" >/dev/null 2>&1; then
    $PB -c "Set :$key $value" "$file"
  else
    $PB -c "Add :$key $type $value" "$file"
  fi
}

echo "==> entitlements"
for f in macos/Runner/DebugProfile.entitlements macos/Runner/Release.entitlements; do
  plist_set "$f" com.apple.security.app-sandbox bool false
  plist_set "$f" com.apple.security.device.bluetooth bool true
  plist_set "$f" com.apple.security.network.server bool true
  plist_set "$f" com.apple.security.automation.apple-events bool true
done

echo "==> Info.plist"
INFO=macos/Runner/Info.plist
plist_set "$INFO" NSBluetoothAlwaysUsageDescription string "AKey キーホルダーと Bluetooth で通信します。"
plist_set "$INFO" NSAppleEventsUsageDescription string "キーに割り当てた音楽の再生・一時停止を行います。"

echo "==> 常駐設定とキー入力・クリック（AppDelegate / MainFlutterWindow）"
cat > macos/Runner/AppDelegate.swift <<'SWIFT'
import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  // ウィンドウを閉じてもアプリは終了しない（BLE 接続とローカル API を維持する）
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return false
  }

  // Dock アイコンのクリックでウィンドウを再表示する
  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if !flag {
      sender.windows.first?.makeKeyAndOrderFront(self)
    }
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
SWIFT

cat > macos/Runner/MainFlutterWindow.swift <<'SWIFT'
import ApplicationServices
import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var inputChannel: FlutterMethodChannel?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    self.title = "AKey"
    self.minSize = NSSize(width: 820, height: 560)
    // 閉じたウィンドウを解放せず、Dock から再表示できるようにする
    self.isReleasedWhenClosed = false

    RegisterGeneratedPlugins(registry: flutterViewController)

    // キー入力・クリック（Accessibility の許可が要る）
    let channel = FlutterMethodChannel(
      name: "akey/input", binaryMessenger: flutterViewController.engine.binaryMessenger)
    channel.setMethodCallHandler(InputHandler.handle)
    inputChannel = channel

    super.awakeFromNib()
  }
}

/// Dart の PlatformAdapter から呼ばれる、キー入力・マウスクリックの送信
enum InputHandler {
  static func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "isTrusted":
      // prompt: true で macOS の許可ダイアログを出し、システム設定の一覧にこのアプリを載せる
      let prompt = args["prompt"] as? Bool ?? false
      let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
      result(AXIsProcessTrustedWithOptions(options))
    case "openSettings":
      let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
      NSWorkspace.shared.open(url)
      result(nil)
    case "click":
      guard AXIsProcessTrusted() else { return result(notTrusted) }
      click(button: args["button"] as? String ?? "left")
      result(nil)
    case "key":
      guard AXIsProcessTrusted() else { return result(notTrusted) }
      let flags = flags(from: args["modifiers"] as? [String] ?? [])
      if let code = args["keyCode"] as? Int {
        press(keyCode: CGKeyCode(code), flags: flags)
      } else if let char = args["char"] as? String, !char.isEmpty {
        if let code = usKeyCodes[char.lowercased()] {
          press(keyCode: code, flags: flags)
        } else {
          type(char, flags: flags)
        }
      } else {
        return result(FlutterError(code: "bad_args", message: "キーが指定されていません", details: nil))
      }
      result(nil)
    case "type":
      guard AXIsProcessTrusted() else { return result(notTrusted) }
      type(args["text"] as? String ?? "", flags: [])
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private static let notTrusted = FlutterError(
    code: "not_trusted", message: "アクセシビリティの許可がありません", details: nil)

  private static func click(button: String) {
    let pos = CGEvent(source: nil)?.location ?? .zero
    let (down, up, mouse): (CGEventType, CGEventType, CGMouseButton) =
      button == "right" ? (.rightMouseDown, .rightMouseUp, .right) : (.leftMouseDown, .leftMouseUp, .left)
    let count = button == "double" ? 2 : 1
    for i in 1...count {
      for type in [down, up] {
        let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: pos, mouseButton: mouse)
        e?.setIntegerValueField(.mouseEventClickState, value: Int64(i))
        e?.post(tap: .cghidEventTap)
      }
    }
  }

  private static func press(keyCode: CGKeyCode, flags: CGEventFlags) {
    for down in [true, false] {
      let e = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: down)
      e?.flags = flags
      e?.post(tap: .cghidEventTap)
    }
  }

  /// 文字をそのまま送る（日本語入力の状態に左右されない）
  private static func type(_ text: String, flags: CGEventFlags) {
    for ch in text {
      let units = Array(String(ch).utf16)
      for down in [true, false] {
        let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
        e?.flags = flags
        e?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
        e?.post(tap: .cghidEventTap)
      }
    }
  }

  private static func flags(from names: [String]) -> CGEventFlags {
    var f = CGEventFlags()
    for n in names {
      switch n {
      case "command": f.insert(.maskCommand)
      case "shift": f.insert(.maskShift)
      case "option": f.insert(.maskAlternate)
      case "control": f.insert(.maskControl)
      default: break
      }
    }
    return f
  }

  /// ショートカット用に、文字キーを US 配列の key code にする（⌘C などはキーコードで送らないと効かない）
  private static let usKeyCodes: [String: CGKeyCode] = [
    "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
    "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19,
    "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28,
    "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38,
    "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47,
    "`": 50,
  ]
}
SWIFT

echo "==> macOS 12.0 以上を対象にする"
perl -pi -e 's/MACOSX_DEPLOYMENT_TARGET = (10\.[0-9]+|11\.[0-9]+);/MACOSX_DEPLOYMENT_TARGET = 12.0;/g' \
  macos/Runner.xcodeproj/project.pbxproj

echo "==> flutter pub get"
flutter pub get

# Podfile は初回ビルド時に作られるので、無ければ作られるのを待たずに作成しておく
if [ ! -f macos/Podfile ]; then
  cat > macos/Podfile <<'POD'
platform :osx, '12.0'

ENV['COCOAPODS_DISABLE_STATS'] = 'true'

project 'Runner', {
  'Debug' => :debug,
  'Profile' => :release,
  'Release' => :release,
}

def flutter_root
  generated_xcode_build_settings_path = File.expand_path(File.join('..', 'Flutter', 'ephemeral', 'Flutter-Generated.xcconfig'), __FILE__)
  unless File.exist?(generated_xcode_build_settings_path)
    raise "#{generated_xcode_build_settings_path} must exist. If you're running pod install manually, make sure \"flutter pub get\" is executed first"
  end

  File.foreach(generated_xcode_build_settings_path) do |line|
    matches = line.match(/FLUTTER_ROOT\=(.*)/)
    return matches[1].strip if matches
  end
  raise "FLUTTER_ROOT not found in #{generated_xcode_build_settings_path}. Try deleting Flutter-Generated.xcconfig, then run \"flutter pub get\""
end

require File.expand_path(File.join('packages', 'flutter_tools', 'bin', 'podhelper'), flutter_root)

flutter_macos_podfile_setup

target 'Runner' do
  use_frameworks!

  flutter_install_all_macos_pods File.dirname(File.realpath(__FILE__))
  target 'RunnerTests' do
    inherit! :search_paths
  end
end

post_install do |installer|
  installer.pods_project.targets.each do |target|
    flutter_additional_macos_build_settings(target)
    target.build_configurations.each do |config|
      config.build_settings['MACOSX_DEPLOYMENT_TARGET'] = '12.0'
    end
  end
end
POD
else
  perl -pi -e "s/^platform :osx, '(10|11)\.[0-9]+'/platform :osx, '12.0'/" macos/Podfile
fi

echo
echo "完了しました。 flutter run -d macos で起動できます。"
