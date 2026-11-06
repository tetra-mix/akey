# AKEY BLASTER — AKey で遊ぶ連打シューティング

キー 1 つで遊ぶシューティングゲーム。AKey を連打するほど強くなる。
AKey アプリが起動していなくても、スペースキー・クリック・タップで遊べる。アプリを後から起動すれば自動でつながる。

### Mac アプリで遊ぶ

```sh
examples/blaster/macos/build.sh --install    # /Applications/AKEY BLASTER.app を作る
```

Launchpad や Finder から「AKEY BLASTER」を開くか、AKey アプリの「開発者」画面の「AKEY BLASTER で遊ぶ」から開く。
必要なのは Xcode のコマンドラインツール（`swiftc`）だけ。⌃⌘F でフルスクリーン、⌘R で最初から。

### ブラウザで遊ぶ

```sh
python3 examples/blaster/blaster.py          # ブラウザでゲームが開く（http://127.0.0.1:47400/）
python3 examples/blaster/blaster.py --no-open --port 47500
```

必要なのは Python 3 と、モダンなブラウザだけ（追加のライブラリは不要）。

## 遊び方

### シューティング

- 砲台の狙いは左右に勝手に振れる。**押すたびに 1 発撃つ**。
- **連打するほど強くなる。** 1 秒に 5 回以上で RAPID（2 連装）、8 回以上で FEVER（3 方向・貫通・得点 2 倍）。
- **長押しして離すと NOVA**（画面全体の衝撃波）。ストックは左下の ○。金色の敵（N）を倒すか、60 体倒すごとに 1 つ増える。
- 敵が点線を越えるとシールドが減る。全部なくなるとゲームオーバー。
- 5 ウェーブごとにボス。連打で押し返す。
- 続けて倒すとコンボになり、得点の倍率が上がる。

### 10 秒連打チャレンジ

10 秒で何回押せるか。1 秒ごとの回数がグラフで出る。

### タイトル画面

2 つのモードが交互に光るので、選びたいほうが光っているときに押す（キーボードなら ← → でも選べる）。

## AKey との連動

| 場面 | LED | 画面（AtomS3 など） |
|---|---|---|
| タイトル | 水色でゆっくり光る | AKEY BLASTER |
| プレイ中 | 緑 → RAPID でオレンジ → FEVER でマゼンタの点滅 | 得点とウェーブ |
| 被弾 | 赤の速い点滅 | |
| ボス戦 | 赤でゆっくり光る | ボスの残り体力 |
| ゲームオーバー | 赤（新記録なら黄色の点滅） | 得点とアイコン |
| 10 秒連打 | 連打の速さで色が変わる | 回数 |

ゲームの画面を開いている間は、AKey アプリのブロック（「AKey がクリックされたとき」など）は動かない。
画面を閉じるか `blaster.py` を終了すると、LED と画面は元に戻り、ブロックも動くようになる。
Mac アプリ版は、ウインドウが画面に見えている間だけキーを使う。しまう（⌘M）・隠す（⌘H）・ほかのウインドウで覆うと、ブロックが動くようになる。

## 仕組み（API の使用例として）

```
AKey ─BLE→ AKey アプリ ─WebSocket→ blaster.py ─Server-Sent Events→ ブラウザ（game.js）
                      ←WebSocket（LED・画面・capture）─         ←HTTP POST（演出）─
```

- `blaster.py` はアプリの WebSocket（`/v1/events`）に接続し、`button` イベントのうち `press` / `release` だけをゲームに流す。
  連打には、クリック判定（ダブルクリックの待ち時間がある）を待たない生の押下イベントが向いている。
- ゲーム画面が開いたら `{"type":"capture","on":true}` を送ってキーを専有し、閉じたら戻す（[docs/api.md](../../docs/api.md)）。
- LED と画面は WebSocket の `led` / `display` メッセージで送る。同じ内容は送り直さず、画面の書き換えは 1 秒に 3 回までに間引く（BLE の帯域を使いすぎないため）。
- ブラウザから AKey の API へは直接つなげない（API はブラウザからのアクセスを拒否する）ので、`blaster.py` が間に入る。
  `blaster.py` も 127.0.0.1 でだけ待ち受け、演出の要求はゲームのページからのもの（Origin が同じ）だけ受ける。

`game.js` の `AKey` オブジェクトが、ゲームから見た AKey の窓口になっている。ほかのゲームを作るときの参考にどうぞ。

Mac アプリ版（`macos/main.swift`）は、`blaster.py` と同じ中継を Swift で行う。ゲームは同じ `index.html` と `game.js` を WKWebView で表示し、
`window.webkit.messageHandlers.akey` で演出を受け取り、`AKey.receive()` でキーの押下を渡す。
