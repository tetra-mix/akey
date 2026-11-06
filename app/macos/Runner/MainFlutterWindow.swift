import ApplicationServices
import Cocoa
import FlutterMacOS
import ServiceManagement
import UserNotifications

class MainFlutterWindow: NSWindow {
  private var inputChannel: FlutterMethodChannel?
  private var systemChannel: FlutterMethodChannel?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    self.title = "AKey"
    self.minSize = NSSize(width: 820, height: 560)
    // ブロック画面でエディタとステージが横に並ぶ広さで開く
    if windowFrame.width < 1200 {
      self.setContentSize(NSSize(width: 1240, height: 800))
      self.center()
    }
    // 閉じたウィンドウを解放せず、Dock から再表示できるようにする
    self.isReleasedWhenClosed = false

    RegisterGeneratedPlugins(registry: flutterViewController)

    // キー入力・クリック（Accessibility の許可が要る）
    let channel = FlutterMethodChannel(
      name: "akey/input", binaryMessenger: flutterViewController.engine.binaryMessenger)
    channel.setMethodCallHandler(InputHandler.handle)
    inputChannel = channel

    // ログイン時の起動・ほかのアプリを開く
    let system = FlutterMethodChannel(
      name: "akey/system", binaryMessenger: flutterViewController.engine.binaryMessenger)
    system.setMethodCallHandler(SystemHandler.handle)
    systemChannel = system

    super.awakeFromNib()
  }
}

/// ログイン時の起動（macOS 13 以降）と、ほかのアプリを開く
enum SystemHandler {
  static func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "loginItem":
      // 使えない macOS では nil
      if #available(macOS 13.0, *) {
        result(SMAppService.mainApp.status == .enabled)
      } else {
        result(nil)
      }
    case "setLoginItem":
      guard #available(macOS 13.0, *) else { return result(nil) }
      do {
        if args["on"] as? Bool ?? false {
          try SMAppService.mainApp.register()
        } else {
          try SMAppService.mainApp.unregister()
        }
        result(SMAppService.mainApp.status == .enabled)
      } catch {
        result(FlutterError(code: "login_item", message: error.localizedDescription, details: nil))
      }
    case "notify":
      notify(title: args["title"] as? String ?? "", body: args["body"] as? String ?? "", result: result)
    case "lockScreen":
      // ロック画面にする（login.framework の SACLockScreenImmediate。公開 API には同等のものが無い）
      guard let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/login", RTLD_NOW),
        let sym = dlsym(handle, "SACLockScreenImmediate")
      else {
        return result(FlutterError(code: "unsupported", message: "この macOS では画面をロックできません", details: nil))
      }
      typealias LockFn = @convention(c) () -> Int32
      _ = unsafeBitCast(sym, to: LockFn.self)()
      result(nil)
    case "openApp":
      // インストールされていなければ false
      guard let id = args["bundleId"] as? String,
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
      else { return result(false) }
      NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
        DispatchQueue.main.async { result(error == nil) }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// AKey のウインドウが手前でも通知を表示する
  private static let presenter = NotificationPresenter()

  /// 通知センターに通知を出す（初回は macOS が許可を求める）
  private static func notify(title: String, body: String, result: @escaping FlutterResult) {
    let center = UNUserNotificationCenter.current()
    center.delegate = presenter
    center.requestAuthorization(options: [.alert, .sound]) { granted, error in
      guard granted else {
        return DispatchQueue.main.async {
          result(FlutterError(code: "denied", message: error?.localizedDescription, details: nil))
        }
      }
      let content = UNMutableNotificationContent()
      content.title = title.isEmpty ? "AKey" : title
      content.body = body
      content.sound = .default
      let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
      center.add(request) { error in
        DispatchQueue.main.async {
          if let error {
            result(FlutterError(code: "notify", message: error.localizedDescription, details: nil))
          } else {
            result(nil)
          }
        }
      }
    }
  }
}

final class NotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
  func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.banner, .sound])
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
