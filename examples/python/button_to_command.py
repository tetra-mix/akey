#!/usr/bin/env python3
"""外部プログラムがボタンイベントを受け取って独自処理をする例。

AKey のボタン操作を受け取り、操作ごとに LED で反応を返す。
実際の用途では handle() の中身を自分の処理に書き換える。

  python3 button_to_command.py
"""

import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import akey_client  # noqa: E402

COLORS = {
    "click": "#00c8ff",
    "double_click": "#aa00ff",
    "long_press": "#ff3000",
}


def handle(event):
    """ボタンのジェスチャーごとの処理"""
    color = COLORS.get(event)
    if color is None:
        return
    print(f"{event} を受け取りました → LED {color} を 3 回点滅", flush=True)
    akey_client.set_led("blink", color, period=300, repeat=3, source="button_to_command")


def main():
    url, token = akey_client.load_config()
    ws_url = url.replace("http://", "ws://", 1) + "/v1/events?token=" + akey_client.urllib.parse.quote(token)
    ws = akey_client.WebSocket(ws_url)
    print("ボタンイベントを待っています（Ctrl+C で終了）", flush=True)
    while True:
        text = ws.recv_text()
        if text is None:
            print("アプリとの接続が切れました", file=sys.stderr)
            return
        msg = json.loads(text)
        if msg.get("type") == "button" and not msg.get("acknowledged"):
            handle(msg["event"])


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        pass
