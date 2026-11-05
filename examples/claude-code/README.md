# コーディングエージェント連携の例（Claude Code）

エージェントの処理が終わったら AKey を緑に点滅させ、キーを押したら消灯（＝確認）する。
入力待ちのときはオレンジでゆっくり光らせる。

プロジェクトの `.claude/settings.json`（またはユーザー設定 `~/.claude/settings.json`）に追加する。
`/path/to/akey` は実際のパスに置き換える。

```json
{
  "hooks": {
    "Stop": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "python3 /path/to/akey/examples/python/akey_client.py led blink '#00ff00' --period 800 --clear-on-press --source claude-code >/dev/null 2>&1 || true"
          }
        ]
      }
    ],
    "Notification": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "python3 /path/to/akey/examples/python/akey_client.py led breathe '#ff8800' --period 2000 --clear-on-press --source claude-code >/dev/null 2>&1 || true"
          }
        ]
      }
    ]
  }
}
```

- `--clear-on-press` を付けているので、キーを押すと LED が消え、そのときの押下ではブロックの「AKey が〜されたとき」を実行しない。
- AKey アプリが起動していなくてもエラーにならないよう `|| true` を付けている。

他のエージェントやスクリプトでも、終了時に同じコマンド（または `PUT /v1/led`）を呼べば同様に使える。

## ブロックと組み合わせる

LED を直接操作する代わりに、メッセージを送ってブロック側で動きを決めることもできる。

```json
"command": "python3 /path/to/akey/examples/python/akey_client.py message claude_done >/dev/null 2>&1 || true"
```

アプリの「ブロック」画面の「例を追加」→「AI エージェントの作業完了を知らせる」を選ぶと、次のスクリプトが入る。

```
メッセージ [claude_done] を受け取ったとき
(完了数) を 1 増やす
LED を [点滅] 色 (緑) 押したら消す ☑
画面に [✓ チェック] (「完了 」と (完了数)) 色 (緑)
```

キーを押すと LED が消え、その押下では他のスクリプト（アプリを開くなど）は動かない。
