# AKey ローカル API（v1）

コンパニオンアプリが外部プログラム向けに公開する API。外部プログラムは BLE を意識せずに、
ボタンイベントの購読と LED の操作ができる。

- 待ち受けアドレス: `127.0.0.1:47290`（ループバックのみ。外部ネットワークからは接続できない）
- 認証: すべてのリクエストにトークンが必要
- 接続情報ファイル: `~/.akey/api.json`（アプリ起動時に書き出す。パーミッション 600）

```json
{
  "url": "http://127.0.0.1:47290",
  "ws": "ws://127.0.0.1:47290/v1/events",
  "token": "…"
}
```

スクリプトはこのファイルを読めば URL とトークンを得られる。トークンはアプリの「開発者」画面でも確認・再生成できる。

## 認証

次のいずれかでトークンを渡す。

- HTTP ヘッダ `Authorization: Bearer <token>`
- WebSocket のみ: クエリ `?token=<token>`

トークンが無い・違う場合は `401`。

ブラウザからの不正利用を防ぐため、`Host` ヘッダが `127.0.0.1` / `localhost` 以外のリクエストと、
`Origin` ヘッダ付きのリクエスト（＝ブラウザからのリクエスト）は `403` で拒否する。

## データ形式

### LED 状態

```json
{
  "mode": "blink",
  "color": "#ff8800",
  "periodMs": 800,
  "repeat": 0,
  "clearOnPress": true,
  "source": "my-agent"
}
```

| キー | 型 | 内容 |
|---|---|---|
| `mode` | string | `off` / `solid` / `blink` / `breathe` |
| `color` | string | `#rrggbb`（省略時 `#ffffff`） |
| `periodMs` | int | 点滅・呼吸の周期（省略時 1000, 100〜10000） |
| `repeat` | int | 繰り返し回数（0 = 無限, 0〜255） |
| `clearOnPress` | bool | `true` の場合、次にキーが押されたら LED を消灯する（通知の「確認」用。このときのボタン操作ではブロックの「AKey が〜されたとき」を実行しない） |
| `source` | string | 設定した主体の名前（任意。イベントで他のプログラムに伝わる） |

複数のプログラムが LED を操作した場合は、v1 では**最後に書き込んだものが有効**。
変更は WebSocket の `led` イベントで全クライアントに通知されるので、他のプログラムは上書きを検知できる。

### 状態

```json
{
  "connection": "connected",
  "transport": "ble",
  "device": {"name": "AKey-3F2A", "id": "a1b2c3d4e5f6", "fw": "0.1.0", "board": "nanoc6", "led": "rgb"},
  "led": { "mode": "off", "color": "#000000", "periodMs": 1000, "repeat": 0, "clearOnPress": false, "source": "app" }
}
```

`connection` は `disconnected` / `scanning` / `connecting` / `connected`。
`transport` は `ble` / `virtual` / `null`。

### 画面の内容

画面付きのデバイス（`device.display` がある。AtomS3 など）で使える。画面の無いデバイスでは保存だけされる（`delivered: false`）。

```json
{"text": "ビルド完了", "fg": "#ffffff", "bg": "#007aff", "size": 0, "source": "my-agent"}
{"icon": "check", "fg": "#00e676", "text": "完了"}
{"timer": 300, "fg": "#ff9100", "text": "休憩"}
```

`icon` と `timer` の両方を指定したときは `timer` が優先される。取得したタイマーには残り秒数 `remaining` が付く。

| キー | 型 | 内容 |
|---|---|---|
| `text` | string | 表示する文字（UTF-8 で 200 バイトまで。`\n` で改行）。空ならステータス表示に戻す |
| `fg` / `bg` | string | 文字色・背景色 `#rrggbb`（省略時 白 / 黒） |
| `size` | int | `0` = 収まる大きさに自動、`1`〜`3` = 倍率 |
| `icon` | string | アイコンを大きく表示する（`check` / `cross` / `alert` / `play` / `pause` / `stop` / `mic` / `mic_off` / `bell` / `heart` / `star`）。`fg` がアイコンの色、`text` は下に出すラベル（60 バイトまで） |
| `timer` | int | 秒数（1〜5999）。デバイスがカウントダウンを表示し、終わると「おわり」で点滅する。キーを押すと消える。`fg` がリングの色、`text` はラベル |
| `source` | string | 設定した主体の名前（任意） |

画面の外周の枠は LED と同じ色で光る（単色 LED のボードでも、指定した色で光る）。
状態（`GET /v1/status`）にも `display` として含まれる。

## HTTP

| メソッド | パス | 内容 |
|---|---|---|
| GET | `/v1/status` | 状態を取得 |
| GET | `/v1/led` | LED 状態を取得 |
| PUT / POST | `/v1/led` | LED を設定（body: LED 状態。`mode` 以外は省略可） |
| DELETE | `/v1/led` | LED を消灯 |
| GET | `/v1/display` | 画面の内容を取得 |
| PUT / POST | `/v1/display` | 画面に文字を表示（body: 画面の内容） |
| DELETE | `/v1/display` | ステータス表示（接続状態とデバイス名）に戻す |
| POST | `/v1/virtual/{event}` | 仮想デバイス使用中のみ。ボタン操作を発生させる（`click` / `double_click` / `long_press` / `press` / `release`） |
| POST | `/v1/messages/{name}` | ブロックの「メッセージ {name} を受け取ったとき」を動かす（body は省略可。`{"value": …}` が「受け取った値」になる） |
| GET | `/v1/variables` | ブロックの変数をすべて取得（`{"variables": {"名前": 値}}`） |
| GET | `/v1/variables/{name}` | 変数を 1 つ取得 |
| PUT / POST | `/v1/variables/{name}` | 変数を書き換える（body: `{"value": 数・文字・true / false}`） |

`{name}` に日本語を使うときは URL エンコードする（例: `/v1/variables/%E5%9B%9E%E6%95%B0`）。
`/v1/messages/{name}` のレスポンスの `scripts` は、そのメッセージで動き始めたスクリプトの数（0 なら受け取るブロックが無い）。
すでに実行中のスクリプトは、終わるまで同じメッセージを受け付けない。

デバイス未接続時の `PUT /v1/led` は `200` を返し、状態はアプリ内に保持され、接続時に送られる。
レスポンスの `delivered` が `false` の場合はデバイスに届いていない。

```sh
TOKEN=$(python3 -c 'import json,os;print(json.load(open(os.path.expanduser("~/.akey/api.json")))["token"])')
curl -s -X PUT http://127.0.0.1:47290/v1/led \
  -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' \
  -d '{"mode":"blink","color":"#00ff00","periodMs":600,"clearOnPress":true,"source":"curl"}'
```

エラーは `{"error": "メッセージ"}` と適切なステータスコード（400 / 401 / 403 / 404 / 409）。

## WebSocket

`ws://127.0.0.1:47290/v1/events?token=<token>`

### サーバー → クライアント

接続直後に `hello` が届き、以降イベントが届く。すべて `ts`（ISO 8601）を含む。

```json
{"type":"hello","status":{…状態…},"ts":"…"}
{"type":"button","event":"click","seq":12,"durationMs":0,"ts":"…"}
{"type":"connection","state":"connected","device":{…},"ts":"…"}
{"type":"led","led":{…LED状態…},"ts":"…"}
{"type":"display","display":{…画面の内容…},"ts":"…"}
{"type":"message","name":"build_done","value":"OK","source":"api","ts":"…"}
{"type":"variable","name":"回数","value":3,"source":"program","ts":"…"}
```

`message` はブロックの「メッセージを送る」や API でメッセージが送られたとき、`variable` は変数の値が変わったときに届く。

`button.event` は `press` / `release` / `click` / `double_click` / `long_press`。
`clearOnPress` による「確認」操作だったボタン操作には `"acknowledged": true` が付く。

### クライアント → サーバー

```json
{"type":"led","led":{"mode":"solid","color":"#ff0000"}}
{"type":"display","display":{"text":"Hi"}}
{"type":"message","name":"build_done","value":"OK"}
{"type":"variable","name":"回数","value":3}
{"type":"capture","on":true,"name":"AKEY BLASTER"}
{"type":"ping"}
```

`capture` はキーの専有。`"on": true` を送ったクライアントが接続している間は、アプリのブロックの「AKey が〜されたとき」「キーが〜とき」が動かない（ボタンイベントは今までどおり全クライアントに届く）。
ゲームのように、連打でアプリの設定（クリックでアプリを開く など）が動いてしまうと困るときに使う。`"on": false` を送るか、接続を切ると元に戻る。
専有中は `GET /v1/status` に `"capturedBy": ["名前"]` が付き、アプリの「ブロック」画面にも表示される。

`ping` には `{"type":"pong"}` を返す。不正なメッセージには `{"type":"error","error":"…"}` を返す。
