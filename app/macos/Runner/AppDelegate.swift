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
