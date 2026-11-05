#!/usr/bin/env python3
"""AKey ローカル API のクライアント（Python 標準ライブラリのみ）

使い方:
  python3 akey_client.py status
  python3 akey_client.py led solid '#ff0000'
  python3 akey_client.py led blink '#00ff00' --period 600 --clear-on-press --source my-script
  python3 akey_client.py off
  python3 akey_client.py listen            # ボタンイベントを表示し続ける
  python3 akey_client.py listen --json     # 受信した JSON をそのまま 1 行ずつ出力

接続情報は ~/.akey/api.json（AKey アプリが起動時に書き出す）から読む。
環境変数 AKEY_URL / AKEY_TOKEN で上書きできる。
"""

import argparse
import base64
import json
import os
import socket
import struct
import sys
import urllib.error
import urllib.parse
import urllib.request


def load_config():
    path = os.path.expanduser("~/.akey/api.json")
    cfg = {}
    if os.path.exists(path):
        with open(path, encoding="utf-8") as f:
            cfg = json.load(f)
    url = os.environ.get("AKEY_URL", cfg.get("url", "http://127.0.0.1:47290"))
    token = os.environ.get("AKEY_TOKEN", cfg.get("token"))
    if not token:
        sys.exit("トークンが見つかりません。AKey アプリを起動するか AKEY_TOKEN を設定してください。")
    return url.rstrip("/"), token


# ---------------------------------------------------------------------------
# HTTP
# ---------------------------------------------------------------------------

def request(method, path, body=None):
    url, token = load_config()
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url + path, data=data, method=method)
    req.add_header("Authorization", f"Bearer {token}")
    if data is not None:
        req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=5) as res:
            return json.loads(res.read().decode())
    except urllib.error.HTTPError as e:
        detail = e.read().decode(errors="replace")
        sys.exit(f"HTTP {e.code}: {detail}")
    except urllib.error.URLError as e:
        sys.exit(f"AKey アプリに接続できません ({url}): {e.reason}")


def parse_value(text):
    """コマンドラインの値: 数として読めれば数、true / false は真偽値、それ以外は文字"""
    if text in ("true", "false"):
        return text == "true"
    try:
        return int(text)
    except ValueError:
        pass
    try:
        return float(text)
    except ValueError:
        return text


def set_led(mode, color="#ffffff", period=1000, repeat=0, clear_on_press=False, source="python"):
    return request("PUT", "/v1/led", {
        "mode": mode,
        "color": color,
        "periodMs": period,
        "repeat": repeat,
        "clearOnPress": clear_on_press,
        "source": source,
    })


# ---------------------------------------------------------------------------
# 最小限の WebSocket クライアント（テキストフレームの受信のみ）
# ---------------------------------------------------------------------------

class WebSocket:
    def __init__(self, ws_url):
        u = urllib.parse.urlparse(ws_url)
        self.sock = socket.create_connection((u.hostname, u.port or 80), timeout=10)
        key = base64.b64encode(os.urandom(16)).decode()
        path = u.path + (f"?{u.query}" if u.query else "")
        handshake = (
            f"GET {path} HTTP/1.1\r\n"
            f"Host: {u.hostname}:{u.port or 80}\r\n"
            "Upgrade: websocket\r\n"
            "Connection: Upgrade\r\n"
            f"Sec-WebSocket-Key: {key}\r\n"
            "Sec-WebSocket-Version: 13\r\n\r\n"
        )
        self.sock.sendall(handshake.encode())
        header = b""
        while b"\r\n\r\n" not in header:
            chunk = self.sock.recv(1024)
            if not chunk:
                raise ConnectionError("ハンドシェイク中に切断されました")
            header += chunk
        head, self.buf = header.split(b"\r\n\r\n", 1)
        status = head.split(b"\r\n", 1)[0].decode()
        if " 101 " not in status:
            raise ConnectionError(f"WebSocket に接続できません: {status}")
        self.sock.settimeout(None)

    def _read(self, n):
        while len(self.buf) < n:
            chunk = self.sock.recv(4096)
            if not chunk:
                raise ConnectionError("切断されました")
            self.buf += chunk
        data, self.buf = self.buf[:n], self.buf[n:]
        return data

    def _send(self, opcode, payload=b""):
        # クライアントからのフレームはマスク必須
        mask = os.urandom(4)
        masked = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
        length = len(payload)
        if length < 126:
            header = struct.pack("!BB", 0x80 | opcode, 0x80 | length)
        elif length < 65536:
            header = struct.pack("!BBH", 0x80 | opcode, 0x80 | 126, length)
        else:
            header = struct.pack("!BBQ", 0x80 | opcode, 0x80 | 127, length)
        self.sock.sendall(header + mask + masked)

    def send_text(self, text):
        self._send(0x1, text.encode())

    def recv_text(self):
        message = b""
        while True:
            b1, b2 = self._read(2)
            fin, opcode = b1 & 0x80, b1 & 0x0F
            length = b2 & 0x7F
            if length == 126:
                length = struct.unpack("!H", self._read(2))[0]
            elif length == 127:
                length = struct.unpack("!Q", self._read(8))[0]
            if b2 & 0x80:
                mask = self._read(4)
                payload = bytes(b ^ mask[i % 4] for i, b in enumerate(self._read(length)))
            else:
                payload = self._read(length)
            if opcode == 0x8:  # close
                return None
            if opcode == 0x9:  # ping → pong
                self._send(0xA, payload)
                continue
            if opcode == 0xA:
                continue
            message += payload
            if fin:
                return message.decode()


def listen(raw_json=False):
    url, token = load_config()
    ws_url = url.replace("http://", "ws://", 1) + "/v1/events?token=" + urllib.parse.quote(token)
    ws = WebSocket(ws_url)
    while True:
        text = ws.recv_text()
        if text is None:
            print("サーバーが接続を閉じました", file=sys.stderr)
            return
        if raw_json:
            print(text, flush=True)
            continue
        msg = json.loads(text)
        t = msg.get("type")
        if t == "hello":
            st = msg["status"]
            dev = (st.get("device") or {}).get("name", "-")
            print(f"接続しました: デバイス={dev} 状態={st['connection']}", flush=True)
        elif t == "button":
            ack = " (通知の確認)" if msg.get("acknowledged") else ""
            print(f"button  {msg['event']:<13} seq={msg['seq']}{ack}", flush=True)
        elif t == "connection":
            print(f"connection  {msg['state']}", flush=True)
        elif t == "led":
            led = msg["led"]
            print(f"led  {led['mode']} {led['color']} ({led['source']})", flush=True)


def main():
    p = argparse.ArgumentParser(description="AKey ローカル API クライアント")
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("status")
    led = sub.add_parser("led")
    led.add_argument("mode", choices=["off", "solid", "blink", "breathe"])
    led.add_argument("color", nargs="?", default="#ffffff")
    led.add_argument("--period", type=int, default=1000)
    led.add_argument("--repeat", type=int, default=0)
    led.add_argument("--clear-on-press", action="store_true")
    led.add_argument("--source", default="python")
    sub.add_parser("off")
    disp = sub.add_parser("display", help="画面付きデバイスに文字を表示（文字を省略するとステータス表示に戻す）")
    disp.add_argument("text", nargs="?", default="")
    disp.add_argument("--fg", default="#ffffff")
    disp.add_argument("--bg", default="#000000")
    disp.add_argument("--size", type=int, default=0, choices=[0, 1, 2, 3])
    disp.add_argument("--icon", help="アイコン（check / cross / alert / play / pause / stop / mic / mic_off / bell / heart / star）。文字は下のラベルになる")
    disp.add_argument("--timer", type=int, help="指定した秒数のタイマーを画面に出す。文字はラベルになる")
    msg = sub.add_parser("message", help="ブロックの「メッセージ … を受け取ったとき」を動かす")
    msg.add_argument("name")
    msg.add_argument("value", nargs="?", help="「受け取った値」になる（数として読めれば数）")
    var = sub.add_parser("var", help="変数を見る・書き換える（名前を省略すると一覧）")
    var.add_argument("name", nargs="?")
    var.add_argument("value", nargs="?")
    ls = sub.add_parser("listen")
    ls.add_argument("--json", action="store_true")
    args = p.parse_args()

    if args.cmd == "status":
        print(json.dumps(request("GET", "/v1/status"), ensure_ascii=False, indent=2))
    elif args.cmd == "led":
        res = set_led(args.mode, args.color, args.period, args.repeat, args.clear_on_press, args.source)
        print(json.dumps(res, ensure_ascii=False))
    elif args.cmd == "off":
        print(json.dumps(request("DELETE", "/v1/led"), ensure_ascii=False))
    elif args.cmd == "display":
        if args.text or args.icon or args.timer:
            body = {"text": args.text, "fg": args.fg, "bg": args.bg, "size": args.size, "source": "python"}
            if args.icon:
                body["icon"] = args.icon
            if args.timer:
                body["timer"] = args.timer
            res = request("PUT", "/v1/display", body)
        else:
            res = request("DELETE", "/v1/display")
        print(json.dumps(res, ensure_ascii=False))
    elif args.cmd == "message":
        body = {} if args.value is None else {"value": parse_value(args.value)}
        res = request("POST", "/v1/messages/" + urllib.parse.quote(args.name, safe=""), body)
        print(json.dumps(res, ensure_ascii=False))
    elif args.cmd == "var":
        if args.name is None:
            res = request("GET", "/v1/variables")
        elif args.value is None:
            res = request("GET", "/v1/variables/" + urllib.parse.quote(args.name, safe=""))
        else:
            res = request("PUT", "/v1/variables/" + urllib.parse.quote(args.name, safe=""), {"value": parse_value(args.value)})
        print(json.dumps(res, ensure_ascii=False))
    elif args.cmd == "listen":
        try:
            listen(args.json)
        except KeyboardInterrupt:
            pass


if __name__ == "__main__":
    main()
