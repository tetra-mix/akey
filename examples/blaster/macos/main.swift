// AKEY BLASTER — Mac アプリ版
//
// ゲーム本体（../index.html, ../game.js）を WKWebView で表示し、AKey アプリのローカル API
// （WebSocket /v1/events）との間を中継する。やっていることは ../blaster.py と同じで、
// ブラウザと Python の代わりにこのアプリが間に入る。
//
//   - キーの押下・解放をゲームへ渡す
//   - ゲームからの LED・画面の演出を AKey アプリへ送る（同じ内容は送らない・画面は間引く）
//   - ウインドウが見えている間だけ "capture" でキーを専有する。
//     しまう・隠す・閉じると、LED と画面を戻して AKey アプリのブロックが動くようにする
//
// ビルド: ./build.sh（--install で /Applications に入れる）

import Cocoa
import WebKit

let gameName = "AKEY BLASTER"

// MARK: - AKey アプリとの接続

final class AKeyLink: NSObject, URLSessionWebSocketDelegate {
  /// ゲームへの知らせ（kind, data）
  var onEvent: ((String, Any) -> Void)?

  private var session: URLSession!
  private var task: URLSessionWebSocketTask?
  private var generation = 0
  private var open = false
  private var status: [String: Any] = ["app": false, "device": NSNull(), "connection": "disconnected"]

  /// ゲームのウインドウが見えているか（そのときだけキーを専有し、演出を出す）
  private(set) var active = false
  private var wantedLed: [String: Any] = ["mode": "off"]
  private var sentLedKey: String?
  private var wantedDisplay: [String: Any]?
  private var displaySentAt = Date.distantPast
  private var displayTimer: Timer?

  override init() {
    super.init()
    session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: .main)
  }

  func start() { connect() }

  private func connect() {
    generation += 1
    let gen = generation
    guard let (url, token) = Self.loadConfig() else {
      setStatus(["app": false, "device": NSNull(), "connection": "disconnected"])
      retry(gen, after: 2)
      return
    }
    var comps = URLComponents(string: url.replacingOccurrences(of: "http://", with: "ws://"))!
    comps.path = "/v1/events"
    comps.queryItems = [URLQueryItem(name: "token", value: token)]
    guard let wsURL = comps.url else { return retry(gen, after: 2) }
    let t = session.webSocketTask(with: wsURL)
    task = t
    t.resume()
    receive(t, gen)
  }

  private func retry(_ gen: Int, after seconds: TimeInterval) {
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
      guard let self, self.generation == gen else { return }
      self.connect()
    }
  }

  private func dropped(_ gen: Int) {
    guard gen == generation else { return }
    task?.cancel()
    task = nil
    open = false
    sentLedKey = nil
    setStatus(["app": false, "device": NSNull(), "connection": "disconnected"])
    retry(gen, after: 1)
  }

  private func receive(_ t: URLSessionWebSocketTask, _ gen: Int) {
    t.receive { [weak self] result in
      guard let self, gen == self.generation else { return }
      switch result {
      case .failure:
        self.dropped(gen)
      case .success(let message):
        if case .string(let text) = message,
          let data = text.data(using: .utf8),
          let msg = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        {
          self.handle(msg)
        }
        self.receive(t, gen)
      }
    }
  }

  func urlSession(
    _ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?
  ) {
    guard webSocketTask === task else { return }
    open = true
    if active { takeOver() }
  }

  func urlSession(
    _ session: URLSession, webSocketTask: URLSessionWebSocketTask,
    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?
  ) {
    if webSocketTask === task { dropped(generation) }
  }

  func urlSession(_ session: URLSession, task t: URLSessionTask, didCompleteWithError error: Error?) {
    if t === task { dropped(generation) }
  }

  private func handle(_ msg: [String: Any]) {
    switch msg["type"] as? String {
    case "hello":
      let st = msg["status"] as? [String: Any] ?? [:]
      setStatus(["app": true, "connection": st["connection"] ?? "disconnected", "device": st["device"] ?? NSNull()])
    case "connection":
      setStatus(["app": true, "connection": msg["state"] ?? "disconnected", "device": msg["device"] ?? NSNull()])
    case "button":
      guard active, let ev = msg["event"] as? String, ev == "press" || ev == "release" else { return }
      onEvent?("button", ["event": ev, "durationMs": msg["durationMs"] ?? 0])
    default:
      break
    }
  }

  private func setStatus(_ s: [String: Any]) {
    status = s
    onEvent?("status", s)
  }

  func pushStatus() { onEvent?("status", status) }

  // MARK: 送信

  private func send(_ obj: [String: Any]) {
    guard open, let t = task,
      let data = try? JSONSerialization.data(withJSONObject: obj),
      let text = String(data: data, encoding: .utf8)
    else { return }
    t.send(.string(text)) { _ in }
  }

  // MARK: ゲームからの演出

  func led(_ state: [String: Any]) {
    var s: [String: Any] = [:]
    for k in ["mode", "color", "periodMs", "repeat"] where state[k] != nil { s[k] = state[k] }
    wantedLed = s
    flushLed()
  }

  private func flushLed() {
    guard active, open else { return }
    let key = Self.key(wantedLed)
    guard key != sentLedKey else { return }
    sentLedKey = key
    send(["type": "led", "led": wantedLed.merging(["source": "blaster"]) { a, _ in a }])
  }

  func display(_ content: [String: Any]) {
    var c: [String: Any] = [:]
    for k in ["text", "fg", "bg", "size", "icon", "timer"] where content[k] != nil { c[k] = content[k] }
    wantedDisplay = c
    scheduleDisplay()
  }

  /// 画面の書き換えは BLE で少し重いので 1 秒に 3 回まで。間引いた分は最後の内容を後で送る
  private func scheduleDisplay() {
    guard active, open, displayTimer == nil, wantedDisplay != nil else { return }
    let wait = 0.33 - Date().timeIntervalSince(displaySentAt)
    if wait > 0 {
      displayTimer = Timer.scheduledTimer(withTimeInterval: wait, repeats: false) { [weak self] _ in
        self?.displayTimer = nil
        self?.scheduleDisplay()
      }
      return
    }
    guard let c = wantedDisplay else { return }
    wantedDisplay = nil
    displaySentAt = Date()
    send(["type": "display", "display": c.merging(["source": "blaster"]) { a, _ in a }])
  }

  // MARK: 専有

  /// ウインドウが見えるようになった / 見えなくなった
  func setActive(_ on: Bool, lastDisplay: [String: Any]?) {
    guard on != active else { return }
    active = on
    if on {
      if let d = lastDisplay, wantedDisplay == nil { wantedDisplay = d }
      takeOver()
    } else {
      release()
    }
  }

  private func takeOver() {
    send(["type": "capture", "on": true, "name": gameName])
    sentLedKey = nil
    flushLed()
    scheduleDisplay()
  }

  /// LED と画面を戻し、キーを AKey アプリへ返す
  func release() {
    displayTimer?.invalidate()
    displayTimer = nil
    sentLedKey = nil
    send(["type": "led", "led": ["mode": "off", "source": "blaster"]])
    send(["type": "display", "display": ["text": "", "source": "blaster"]])
    send(["type": "capture", "on": false])
  }

  private static func key(_ obj: [String: Any]) -> String {
    let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])
    return data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
  }

  /// ~/.akey/api.json（AKey アプリが書き出す接続先とトークン）
  static func loadConfig() -> (String, String)? {
    let env = ProcessInfo.processInfo.environment
    let path = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".akey/api.json")
    var cfg: [String: Any] = [:]
    if let data = try? Data(contentsOf: path),
      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    {
      cfg = obj
    }
    let url = env["AKEY_URL"] ?? cfg["url"] as? String ?? "http://127.0.0.1:47290"
    guard let token = env["AKEY_TOKEN"] ?? cfg["token"] as? String, !token.isEmpty else { return nil }
    return (url.hasSuffix("/") ? String(url.dropLast()) : url, token)
  }
}

// MARK: - ゲーム画面

/// WKUserContentController は登録したハンドラを強く持つので、循環しないよう間に挟む
final class WeakHandler: NSObject, WKScriptMessageHandler {
  weak var target: WKScriptMessageHandler?
  init(_ target: WKScriptMessageHandler) { self.target = target }
  func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
    target?.userContentController(c, didReceive: message)
  }
}

final class GameView: WKWebView {
  // 押したキーをゲームが使わなくても、警告音を鳴らさない
  override func noResponder(for eventSelector: Selector) {}
}

final class AppDelegate: NSObject, NSApplicationDelegate, WKScriptMessageHandler, WKNavigationDelegate {
  var window: NSWindow!
  var web: GameView!
  let link = AKeyLink()
  var ready = false
  var lastDisplay: [String: Any]?

  func applicationDidFinishLaunching(_ notification: Notification) {
    buildMenu()

    let config = WKWebViewConfiguration()
    config.mediaTypesRequiringUserActionForPlayback = []  // AKey を押しただけで音が出るように
    config.userContentController.add(WeakHandler(self), name: "akey")
    // 右クリックのメニュー（再読み込みなど）や文字の選択を出さない
    let noMenu = WKUserScript(
      source: """
        addEventListener('contextmenu', (e) => e.preventDefault());
        document.addEventListener('DOMContentLoaded', () => {
          const h = document.getElementById('hint');
          if (h) h.textContent = 'スペース / クリックでも遊べます ・ M で消音 ・ ⌃⌘F でフルスクリーン';
        });
        """,
      injectionTime: .atDocumentStart, forMainFrameOnly: true)
    config.userContentController.addUserScript(noMenu)

    web = GameView(frame: .zero, configuration: config)
    web.navigationDelegate = self
    web.setValue(false, forKey: "drawsBackground")
    web.allowsMagnification = false

    window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered, defer: false)
    window.title = gameName
    window.appearance = NSAppearance(named: .darkAqua)
    window.backgroundColor = NSColor(red: 0.02, green: 0.024, blue: 0.05, alpha: 1)
    window.minSize = NSSize(width: 640, height: 480)
    window.collectionBehavior = [.fullScreenPrimary]
    window.contentView = web
    window.setFrameAutosaveName("AKEYBlasterWindow")
    if !window.setFrameUsingName("AKEYBlasterWindow") { window.center() }
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(web)

    link.onEvent = { [weak self] kind, data in self?.toGame(kind, data) }
    let nc = NotificationCenter.default
    for name in [
      NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
      NSWindow.didDeminiaturizeNotification, NSApplication.didHideNotification, NSApplication.didUnhideNotification,
    ] {
      nc.addObserver(self, selector: #selector(updateActive), name: name, object: nil)
    }
    loadGame()
    link.start()
  }

  /// index.html に game.js を埋め込んで読み込む。
  /// http の baseURL にしておくと、最高記録（localStorage）がアプリを閉じても残る
  func loadGame() {
    let res = Bundle.main.resourceURL!
    guard var html = try? String(contentsOf: res.appendingPathComponent("index.html"), encoding: .utf8),
      let js = try? String(contentsOf: res.appendingPathComponent("game.js"), encoding: .utf8)
    else {
      fatalError("ゲームのファイルが見つかりません")
    }
    html = html.replacingOccurrences(
      of: "<script src=\"game.js\"></script>", with: "<script>\n\(js)\n</script>")
    web.loadHTMLString(html, baseURL: URL(string: "http://blaster.akey.localhost/"))
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    ready = true
    link.pushStatus()
  }

  /// ページの外へは出ない（リンクなどは既定のブラウザで開く）
  func webView(
    _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    if action.navigationType == .linkActivated, let url = action.request.url {
      NSWorkspace.shared.open(url)
      return decisionHandler(.cancel)
    }
    decisionHandler(.allow)
  }

  /// ゲームが落ちたら（WebContent のプロセスが終わったら）読み込み直す
  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    ready = false
    loadGame()
  }

  func toGame(_ kind: String, _ data: Any) {
    guard ready,
      let json = try? JSONSerialization.data(withJSONObject: data),
      let text = String(data: json, encoding: .utf8)
    else { return }
    web.evaluateJavaScript("window.AKey && AKey.receive('\(kind)', \(text)); undefined", completionHandler: nil)
  }

  func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
    guard let m = message.body as? [String: Any], let body = m["body"] as? [String: Any] else { return }
    switch m["type"] as? String {
    case "led": link.led(body)
    case "display":
      lastDisplay = body
      link.display(body)
    default: break
    }
  }

  // ウインドウが画面に見えている間だけキーを専有する（しまう・隠す・ほかのウインドウで覆うと返す）。
  // 手前にあるかどうかで決めると、通知やダイアログが一瞬前に出ただけでゲームが止まってしまう
  @objc func updateActive() {
    let visible = window.occlusionState.contains(.visible) && !window.isMiniaturized && !NSApp.isHidden
    guard visible != link.active else { return }
    link.setActive(visible, lastDisplay: visible ? lastDisplay : nil)
    // 押しっぱなしのまま離れても、ゲームが押されたままと思わないように
    if !visible { toGame("button", ["event": "release", "durationMs": 0]) }
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

  func applicationWillTerminate(_ notification: Notification) {
    if link.active { link.release() }
    // 送信が終わるのを少しだけ待つ
    RunLoop.current.run(until: Date().addingTimeInterval(0.25))
  }

  func buildMenu() {
    let main = NSMenu()

    let appItem = NSMenuItem()
    let appMenu = NSMenu()
    appMenu.addItem(
      withTitle: "\(gameName) について", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
      keyEquivalent: "")
    appMenu.addItem(.separator())
    appMenu.addItem(withTitle: "\(gameName) を隠す", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
    let others = appMenu.addItem(
      withTitle: "ほかを隠す", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
    others.keyEquivalentModifierMask = [.command, .option]
    appMenu.addItem(.separator())
    appMenu.addItem(withTitle: "\(gameName) を終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    appItem.submenu = appMenu
    main.addItem(appItem)

    let viewItem = NSMenuItem()
    let viewMenu = NSMenu(title: "表示")
    let full = viewMenu.addItem(
      withTitle: "フルスクリーンにする", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
    full.keyEquivalentModifierMask = [.command, .control]
    viewMenu.addItem(withTitle: "最初から", action: #selector(restart), keyEquivalent: "r")
    viewItem.submenu = viewMenu
    main.addItem(viewItem)

    let winItem = NSMenuItem()
    let winMenu = NSMenu(title: "ウインドウ")
    winMenu.addItem(withTitle: "しまう", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
    winMenu.addItem(withTitle: "閉じる", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    winItem.submenu = winMenu
    main.addItem(winItem)
    NSApp.windowsMenu = winMenu

    NSApp.mainMenu = main
  }

  @objc func restart() {
    ready = false
    loadGame()
  }
}

// kill（SIGTERM）でも ⌘Q と同じように LED と画面を戻してから終わる
signal(SIGTERM, SIG_IGN)
let sigterm = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
sigterm.setEventHandler { NSApp.terminate(nil) }
sigterm.resume()

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.activate(ignoringOtherApps: true)
app.run()
