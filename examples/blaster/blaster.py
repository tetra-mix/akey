#!/usr/bin/env python3
"""AKEY BLASTER — AKey を連打して遊ぶシューティングゲーム（Python 標準ライブラリのみ）

    python3 examples/blaster/blaster.py          # ブラウザでゲームが開く
    python3 examples/blaster/blaster.py --no-open

仕組み:
  AKey アプリのローカル API（WebSocket）からキーの押下・解放を受け取り、
  ブラウザのゲームへ Server-Sent Events で流す。ゲームからの LED・画面の演出は
  このプログラムが AKey アプリの API へ中継する。

  ブラウザから AKey の API へは直接つなげない（API はブラウザからのアクセスを拒否する）ので、
  このプログラムが間に入る。ゲームの最中は API の "capture" でキーを専有し、
  AKey アプリのブロック（クリックでアプリを開く など）が動かないようにする。

AKey が無くても、スペースキー・クリックで遊べる。
"""

import argparse
import json
import os
import queue
import signal
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import webbrowser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "python"))
from akey_client import WebSocket  # noqa: E402

GAME_NAME = "AKEY BLASTER"
STATIC = {
    "/": ("index.html", "text/html; charset=utf-8"),
    "/index.html": ("index.html", "text/html; charset=utf-8"),
    "/game.js": ("game.js", "text/javascript; charset=utf-8"),
}


def load_config():
    path = os.path.expanduser("~/.akey/api.json")
    cfg = {}
    try:
        with open(path, encoding="utf-8") as f:
            cfg = json.load(f)
    except (OSError, ValueError):
        pass
    url = os.environ.get("AKEY_URL", cfg.get("url", "http://127.0.0.1:47290")).rstrip("/")
    token = os.environ.get("AKEY_TOKEN", cfg.get("token"))
    return url, token


# ---------------------------------------------------------------------------
# ゲーム画面へのイベント配信（Server-Sent Events）
# ---------------------------------------------------------------------------

class Hub:
    def __init__(self):
        self.lock = threading.Lock()
        self.clients = set()
        self.status = {"app": False, "device": None, "connection": "disconnected"}
        self.on_players_changed = None  # ゲーム画面の数が 0 ⇄ 1 以上に変わったとき

    @property
    def players(self):
        return len(self.clients)

    def subscribe(self):
        q = queue.Queue(maxsize=256)
        with self.lock:
            self.clients.add(q)
            first = len(self.clients) == 1
        q.put(("status", self.status))
        if first and self.on_players_changed:
            self.on_players_changed(True)
        return q

    def unsubscribe(self, q):
        with self.lock:
            self.clients.discard(q)
            last = not self.clients
        if last and self.on_players_changed:
            self.on_players_changed(False)

    def publish(self, kind, data):
        with self.lock:
            clients = list(self.clients)
        for q in clients:
            try:
                q.put_nowait((kind, data))
            except queue.Full:
                pass

    def set_status(self, **kw):
        self.status = {**self.status, **kw}
        self.publish("status", self.status)


# ---------------------------------------------------------------------------
# AKey アプリとの接続
# ---------------------------------------------------------------------------

class AKeyLink:
    """AKey アプリの WebSocket につなぎ続ける（アプリが後から起動しても自動でつながる）"""

    def __init__(self, hub):
        self.hub = hub
        self.ws = None
        self.send_lock = threading.Lock()
        self.last_led = None
        self.last_display_at = 0.0
        self.pending_display = None
        self.display_lock = threading.Lock()

    def run(self):
        while True:
            url, token = load_config()
            if not token:
                self.hub.set_status(app=False)
                time.sleep(2)
                continue
            ws_url = url.replace("http://", "ws://", 1) + "/v1/events?token=" + urllib.parse.quote(token)
            try:
                ws = WebSocket(ws_url)
            except OSError:
                self.hub.set_status(app=False, device=None, connection="disconnected")
                time.sleep(2)
                continue
            self.ws = ws
            self.last_led = None
            if self.hub.players:
                self._send({"type": "capture", "on": True, "name": GAME_NAME})
            try:
                while True:
                    text = ws.recv_text()
                    if text is None:
                        break
                    self._on_message(json.loads(text))
            except (OSError, ConnectionError, ValueError):
                pass
            finally:
                self.ws = None
                self.hub.set_status(app=False, device=None, connection="disconnected")
            time.sleep(1)

    def _on_message(self, msg):
        t = msg.get("type")
        if t == "hello":
            st = msg.get("status", {})
            self.hub.set_status(app=True, connection=st.get("connection"), device=st.get("device"))
        elif t == "connection":
            self.hub.set_status(connection=msg.get("state"), device=msg.get("device"))
        elif t == "button" and msg.get("event") in ("press", "release"):
            self.hub.publish("button", {"event": msg["event"], "durationMs": msg.get("durationMs", 0)})

    def _send(self, obj):
        ws = self.ws
        if ws is None:
            return False
        try:
            with self.send_lock:
                ws.send_text(json.dumps(obj))
            return True
        except OSError:
            return False

    # --- ゲームからの演出（WebSocket で送るので速い。同じ内容は送り直さない） ---

    def led(self, state):
        key = json.dumps(state, sort_keys=True)
        if key == self.last_led:
            return
        if self._send({"type": "led", "led": {**state, "source": "blaster"}}):
            self.last_led = key

    def display(self, content):
        # 画面の書き換えは BLE で少し重いので 1 秒に 3 回まで。間引いた分は最後の内容を後で送る
        with self.display_lock:
            self.pending_display = content
            wait = 0.33 - (time.monotonic() - self.last_display_at)
            if wait > 0:
                threading.Timer(wait, self._flush_display).start()
                return
        self._flush_display()

    def _flush_display(self):
        with self.display_lock:
            content = self.pending_display
            self.pending_display = None
            if content is None:
                return
            self.last_display_at = time.monotonic()
        self._send({"type": "display", "display": {**content, "source": "blaster"}})

    def players_changed(self, playing):
        """ゲーム画面を開いている間だけキーを専有する。閉じたら LED と画面も元に戻す"""
        if playing:
            self._send({"type": "capture", "on": True, "name": GAME_NAME})
        else:
            self.release()

    def release(self):
        self.last_led = None
        self._send({"type": "led", "led": {"mode": "off", "source": "blaster"}})
        self._send({"type": "display", "display": {"text": "", "source": "blaster"}})
        self._send({"type": "capture", "on": False})


# ---------------------------------------------------------------------------
# HTTP サーバー（ゲームの配信と演出の中継）
# ---------------------------------------------------------------------------

def make_handler(hub, link, port):
    allowed_hosts = {f"127.0.0.1:{port}", f"localhost:{port}"}
    allowed_origins = {f"http://{h}" for h in allowed_hosts}

    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, fmt, *args):
            pass

        def _host_ok(self):
            # DNS リバインディング対策
            return self.headers.get("Host") in allowed_hosts

        def _send(self, status, body=b"", ctype="text/plain; charset=utf-8", extra=None):
            self.send_response(status)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            for k, v in (extra or {}).items():
                self.send_header(k, v)
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self):
            if not self._host_ok():
                return self._send(403, b"forbidden")
            path = urllib.parse.urlparse(self.path).path
            if path in STATIC:
                name, ctype = STATIC[path]
                with open(os.path.join(HERE, name), "rb") as f:
                    return self._send(200, f.read(), ctype)
            if path == "/events":
                return self._events()
            return self._send(404, b"not found")

        def _events(self):
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Connection", "keep-alive")
            self.end_headers()
            q = hub.subscribe()
            try:
                while True:
                    try:
                        kind, data = q.get(timeout=3)  # 切断に早く気づくよう短めに
                        chunk = f"event: {kind}\ndata: {json.dumps(data)}\n\n"
                    except queue.Empty:
                        chunk = ": ping\n\n"
                    self.wfile.write(chunk.encode())
                    self.wfile.flush()
            except OSError:
                pass
            finally:
                hub.unsubscribe(q)

        def do_POST(self):
            # 他のサイトから LED を操作されないよう、このゲームのページからの要求だけ受ける
            if not self._host_ok() or self.headers.get("Origin") not in allowed_origins:
                return self._send(403, b"forbidden")
            length = min(int(self.headers.get("Content-Length") or 0), 8192)
            try:
                body = json.loads(self.rfile.read(length) or b"{}")
            except ValueError:
                return self._send(400, b"bad json")
            path = urllib.parse.urlparse(self.path).path
            if path == "/led" and isinstance(body, dict):
                link.led({k: body[k] for k in ("mode", "color", "periodMs", "repeat") if k in body})
            elif path == "/display" and isinstance(body, dict):
                link.display({k: body[k] for k in ("text", "fg", "bg", "size", "icon", "timer") if k in body})
            else:
                return self._send(404, b"not found")
            return self._send(204)

    return Handler


class QuietServer(ThreadingHTTPServer):
    daemon_threads = True

    def handle_error(self, request, client_address):
        # ブラウザがタブを閉じたときの切断などは表示しない
        if not isinstance(sys.exc_info()[1], (ConnectionError, BrokenPipeError, TimeoutError)):
            super().handle_error(request, client_address)


def main():
    p = argparse.ArgumentParser(description="AKEY BLASTER — AKey を連打して遊ぶシューティングゲーム")
    p.add_argument("--port", type=int, default=47400)
    p.add_argument("--no-open", action="store_true", help="ブラウザを開かない")
    args = p.parse_args()

    hub = Hub()
    link = AKeyLink(hub)
    hub.on_players_changed = link.players_changed
    threading.Thread(target=link.run, daemon=True).start()

    try:
        server = QuietServer(("127.0.0.1", args.port), make_handler(hub, link, args.port))
    except OSError as e:
        sys.exit(f"ポート {args.port} で待ち受けできません（もう起動していませんか？）: {e}")
    url = f"http://127.0.0.1:{args.port}/"
    print(f"{GAME_NAME}: {url}  （終了は Ctrl+C）", flush=True)
    if not args.no_open:
        threading.Timer(0.5, lambda: webbrowser.open(url)).start()
    # kill（SIGTERM）でも Ctrl+C と同じように後片付けする
    signal.signal(signal.SIGTERM, lambda *_: (_ for _ in ()).throw(KeyboardInterrupt()))
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        link.release()
        server.server_close()


if __name__ == "__main__":
    main()
