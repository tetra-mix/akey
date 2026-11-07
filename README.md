# AKey — キースイッチ型スマートキーホルダー（MVP）

「持ち歩ける、プログラマブルな 1 キー」。キースイッチ 1 個と ESP32 を載せたキーホルダーを BLE で Mac につなぎ、
キー操作でアプリや URL を開いたり、外部プログラムから LED を光らせたりできる。

企画書 v0.1 の「10. 最初の MVP」の範囲を実装している。

## 構成

```
akey/
├── firmware/akey/          ESP32 ファームウェア（Arduino）
├── app/                    コンパニオンアプリ（Flutter / macOS）
├── docs/
│   ├── protocol.md         BLE GATT 仕様（ファーム ⇄ アプリ）
│   └── api.md              ローカル API 仕様（アプリ ⇄ 外部プログラム）
└── examples/
    ├── python/             API クライアント（標準ライブラリのみ）
    ├── blaster/            AKey で遊ぶ連打シューティング（API の使用例）
    └── claude-code/        コーディングエージェント連携の例
```

```
[キースイッチ]──[ESP32]  ⇄ BLE ⇄  [コンパニオンアプリ (macOS)]  ⇄ HTTP / WebSocket (127.0.0.1) ⇄  [外部プログラム]
                                       │
                                       └─ アプリ起動・URL オープン・音楽再生
```

アプリ内部は企画書のモジュール分割どおり:

| モジュール | ファイル |
|---|---|
| Device Manager | `app/lib/src/core/device_manager.dart` |
| BLE Transport（＋仮想デバイス） | `app/lib/src/transport/` |
| Event Manager | `app/lib/src/core/events.dart` |
| Action Engine（1 つの動作を実行） | `app/lib/src/core/action_engine.dart` |
| Program Runner（ブロックのプログラムを実行するインタプリタ） | `app/lib/src/program/runner.dart` |
| ブロックエディタ（Blockly を WebView で表示） | `app/lib/src/ui/blockly_editor.dart`、`app/assets/blockly/` |
| LED Controller | `app/lib/src/core/led_controller.dart` |
| Local API Server | `app/lib/src/api/local_api_server.dart` |
| Settings Manager | `app/lib/src/core/settings.dart` |
| Platform Adapter | `app/lib/src/platform/platform_adapter.dart` |

## 1. ファームウェア

### 対応ボード

| ボード | Arduino のボード名 | キースイッチの接続先 | LED |
|---|---|---|---|
| M5Stack NanoC6 | `M5NanoC6` | Grove G1（黄線）と GND | 内蔵 RGB |
| M5Stack Atom Lite | `M5Atom` | Grove G32 と GND | 内蔵 RGB |
| M5Stack AtomS3 Lite | `M5AtomS3` | Grove G1 と GND | 内蔵 RGB |
| M5Stack AtomS3（画面付き） | `M5AtomS3` | G5 と GND | 外付け単色 LED（G7 → 抵抗 → LED → GND） |

キースイッチの 2 本の足を、上表のピンと GND に直接配線する（内部プルアップを使うので抵抗は不要）。
本体ボタンも同じキーとして扱うので、配線前でも本体ボタンで動作確認できる。
ピンを変える場合は `firmware/akey/board_config.h` の `AKEY_KEY_PIN` を書き換える。
AtomS3 は画面付きと Lite を自動で見分けられないので、`board_config.h` の `AKEY_ATOMS3_SCREEN` で選ぶ（初期値は画面付き）。

### 書き込み

必要なもの: Arduino IDE 2.x、または arduino-cli。ボードマネージャで **esp32 by Espressif Systems 3.x** を入れる。外部ライブラリは不要（画面付きの AtomS3 のみ M5GFX が必要。ライブラリマネージャで「M5GFX」を入れる）。

Arduino IDE の場合は `firmware/akey/akey.ino` を開き、ボードを選び、**Partition Scheme を「No OTA (2MB APP/2MB SPIFFS)」** にして書き込む（BLE を使うとデフォルトの 1.2MB では足りない場合があるため）。

arduino-cli の場合:

```sh
cd firmware
# NanoC6
arduino-cli compile --upload -p /dev/cu.usbmodemXXXX \
  --fqbn esp32:esp32:m5stack_nanoc6:PartitionScheme=no_ota akey
# Atom Lite は --fqbn esp32:esp32:m5stack_atom:PartitionScheme=no_ota
# AtomS3 は  --fqbn esp32:esp32:m5stack_atoms3:PartitionScheme=no_ota
```

起動するとシリアル（115200bps）に `[ble] advertising as AKey-XXXX` と出て、LED が 2 秒ごとに青く光る（未接続の表示）。

## 2. コンパニオンアプリ（macOS）

必要なもの: Flutter 3.32 以上、Xcode、CocoaPods。

```sh
cd app
./tool/setup_macos.sh    # 初回のみ: macOS プロジェクト生成と Bluetooth 権限などの設定
flutter run -d macos
```

`setup_macos.sh` が行うこと:
- `flutter create --platforms=macos` で macOS のプロジェクトファイルを生成
- Bluetooth の entitlement と利用目的の説明を追加
- App Sandbox を無効化（`open` コマンドでアプリや URL を開くため）
- ウィンドウを閉じてもアプリを終了させない（BLE 接続とローカル API を維持し、Dock から再表示できる）

初回起動時に Bluetooth の使用許可を求められるので許可する。

テスト: `flutter test`

#### /Applications に入れる

```sh
app/scripts/install_macos.sh    # Release でビルドして /Applications/AKey.app に入れ、起動する
```

- 「デバイス」画面の「Mac にログインしたら AKey を起動する」をオンにすると、いつでもブロックと API が使える。
- キー入力・クリックのブロックを使うには、システム設定 › プライバシーとセキュリティ › アクセシビリティで AKey を許可する。
- 開発用の証明書（Apple Development）があれば、それで署名し直す（入れ直しても許可が外れない）。
- `flutter build macos --release` は、いまの Xcode の `lipo` と Flutter の組み合わせでユニバーサルビルドに失敗するため、このスクリプトはこの Mac のアーキテクチャだけでビルドする。

### 画面

| 画面 | 内容 |
|---|---|
| デバイス | 検索・接続・切断、接続状態の表示、デバイス設定（ダブルクリック判定時間・長押し時間・LED の明るさ）、仮想デバイス、ログイン時の起動 |
| ブロック | Scratch のようにブロックを組み合わせて動きを作る（下の「ブロック」を参照）。右側のステージで LED・画面のプレビュー、ボタン操作の試し押し、変数、ログを見られる |
| LED | 色・点灯/点滅/呼吸・周期・回数の手動設定、「次の押下で消灯」 |
| 開発者 | API の URL・トークン（表示/コピー/再生成）、AKEY BLASTER を開く、試せる curl コマンド、イベントログ |

一度接続したデバイスは記憶し、次回起動時や切断時に自動で再接続する。

### ブロック

「〜したとき」のブロック（きっかけ）の下に、実行したいブロックを積む。

- きっかけをクリックするとその場で実行し、実行中のブロックは黄色く光る。もう一度クリックすると止まる（Scratch と同じ）。
- 失敗したブロックには警告マークが付き、クリックすると理由が出る。
- 上の「例を追加」から、よく使う組み合わせ（Zoom のミュート切り替え、ポモドーロタイマー、AI エージェントの完了通知、長押しで画面ロックなど）をそのまま入れられる。
- ブロックにマウスを重ねると説明が出る。

| カテゴリ | ブロック |
|---|---|
| イベント | AKey が [クリック / ダブルクリック / 長押し] されたとき、キーが [押された / 離された] とき、メッセージ [名前] を受け取ったとき、タイマーが終わったとき、AKey と [つながった / 切れた] とき、▶ 開始したとき（アプリ起動時とステージの ▶）、[N] 秒ごと、メッセージを送る |
| アプリ | アプリを開く（アプリ名の候補が出る）、URL を開く、音楽の再生 / 一時停止、音量、HTTP リクエスト |
| Mac | ショートカットを実行（ショートカット.app。名前の候補が出る）、通知を出す、〜と話す（読み上げ）、システムサウンドを鳴らす、クリップボードにコピー、画面をロックする |
| キー入力 | キーを押す（欄をクリックして実際にキーを押すと cmd+shift+a のように記録される）、文字を入力する、マウスをクリック |
| LED・画面 | LED を点灯 / 点滅 / 呼吸（「押したら消す」にチェックすると、次の押下で消えて通知の確認になる）、LED を消す、画面に文字 / アイコン / タイマー（分・秒）、画面を元に戻す |
| 制御 | 待つ、くり返す、ずっと、もし〜なら（でなければ）、〜まで待つ、〜の間くり返す、交互に（実行するたびに 1 回目と 2 回目を入れ替える）、止める |
| 調べる | キーが押されている、LED が点いている、AKey とつながっている、一番手前のアプリ、現在の時・分・曜日など、受け取った値、クリップボード、バッテリー残量、音量 |
| 演算 | 四則演算、乱数、余り、比較、かつ / または / ではない、「(a) と (b)」で文字をつなぐ、長さ、含む |
| 変数 | 変数を作る・代入する・増やす。値はアプリを再起動しても残り、ステージでクリックして書き換えたり、ローカル API から読み書きしたりできる |
| 自作 | 自分のブロック（関数）を定義する。引数・戻り値・再帰も使える |

- ブロックは自由に置かず、スクリプトは自動で縦に並ぶ。
- 同じスクリプトが実行中のときに同じきっかけが来たら、後から来た方は無視する。
- 「ずっと」でも処理を譲りながら回るのでアプリは固まらない。止めるにはきっかけをクリックするか、ステージの ■ を押す。
- 実行はアプリ（Dart）側のインタプリタ（`app/lib/src/program/runner.dart`）が行う。エディタ（WebView の中の [Blockly](https://github.com/RaspberryPiFoundation/blockly) 13.4、Apache-2.0）は編集だけを担当する。プログラムは Blockly の JSON 形式で設定ファイルに保存する。
- 以前の「アクション」画面の設定（クリック・ダブルクリック・長押しのレシピ）は、初回起動時に同じ動きをするブロックに変換される。元の設定は `settings.json.v2.bak` として残る。

例: Zoom を使っているときだけミュートを切り替える（「例を追加」にもある）

```
AKey が [クリック] されたとき
もし 〈(一番手前のアプリ) に (zoom) が含まれる〉 なら
    キー (cmd+shift+a) を押す
    交互に（1 回目）
        画面に [🔇 ミュート] (ミュート) 色 (赤)
    2 回目
        画面に [🎤 マイク] (発言中) 色 (緑)
```

### 仮想デバイス

「デバイス」画面の **仮想デバイスに接続** を押すと、実機なしで同じ動作を試せる。画面上の仮想キーを押すと実機と同じジェスチャー判定が行われ、仮想 LED に表示が出る。
API から `POST /v1/virtual/click` などでボタン操作を発生させることもできる。

## 3. 外部プログラムから使う

アプリが起動すると `~/.akey/api.json` に API の URL とトークンが書き出される（パーミッション 600）。

```sh
cd examples/python
python3 akey_client.py status                                  # 状態
python3 akey_client.py led blink '#00ff00' --clear-on-press    # LED を緑で点滅（押したら消える）
python3 akey_client.py off                                     # 消灯
python3 akey_client.py listen                                  # ボタンイベントを受け取る
python3 akey_client.py message build_done OK                   # ブロックの「メッセージ build_done を受け取ったとき」を動かす
python3 akey_client.py var 残りタスク 3                          # ブロックの変数を書き換える（名前だけなら読む、省略で一覧）
python3 button_to_command.py                                   # イベントを受けて独自処理をする例
```

API の詳細は [docs/api.md](docs/api.md)、Claude Code との連携は [examples/claude-code](examples/claude-code/README.md)。

### 連打シューティング「AKEY BLASTER」

AKey を連打して遊ぶゲーム。ローカル API の使い方の例も兼ねている（[examples/blaster](examples/blaster/README.md)）。

```sh
examples/blaster/macos/build.sh --install   # Mac アプリにして /Applications に入れる（Launchpad から遊べる）
python3 examples/blaster/blaster.py         # または、ブラウザで遊ぶ（Python 標準ライブラリのみ）
```


## デモ手順（NT東京の完成条件）

1. **ボタンでアプリが開く** — 「ブロック」画面の「AKey が クリック されたとき → Calculator を開く」（初期値）のまま、キーを押す。
2. **Mac 上のプログラムから LED を操作** — `python3 akey_client.py led breathe '#ff00ff'`
3. **外部プログラムがボタンイベントを受け取る** — `python3 akey_client.py listen` を実行した状態でキーを押す。

おすすめの見せ方: Claude Code のフックを設定し、エージェントの作業完了で LED が光る → キーを押して確認、の流れ。

## 決めたこと（企画書の未決定事項について）

| 項目 | MVP での扱い |
|---|---|
| GATT 仕様 | [docs/protocol.md](docs/protocol.md) で定義（独自サービス 1 つ・Characteristic 4 つ） |
| ジェスチャー判定 | ファームウェアで判定（クリック・ダブルクリック・長押し）。生の押下/解放も送るので外部で独自判定も可能。ダブルクリック判定は 250ms、0 にするとクリックが遅延なしになる |
| 複数プログラムの LED 制御 | 最後に書いたものが有効。変更は WebSocket で全クライアントに通知 |
| LED 状態の同期 | アプリが状態を保持し、接続・再接続時に書き直す。回数指定の点滅は終了時にアプリ側も消灯扱いにする |
| 複数の接続先 | 同時接続は 1 台。切断されるとすぐ再アドバタイズ |
| API のセキュリティ | 127.0.0.1 のみ・トークン必須・ブラウザ（Origin 付き）と不正な Host を拒否 |

## 制約と今後

- macOS のみ動作確認対象。Windows / Android 対応は Platform Adapter を追加する（BLE ライブラリ universal_ble は両方に対応）。
- 接続先ごとのブロック設定（A-10）、通知連携（A-08）、複数デバイス（A-09）は未実装。
- メニューバー常駐やログイン時の自動起動は未実装（ウィンドウを閉じての常駐はできる）。
- 「音楽の再生/一時停止」は Music.app / Spotify を AppleScript で操作する。初回に macOS が操作の許可を求める。
- 「キーを押す」「文字を入力する」は System Events で、「マウスをクリック」は今のカーソル位置に CoreGraphics でクリックを送る。初回はシステム設定 → プライバシーとセキュリティ → アクセシビリティで akey_companion を許可する。開発版はビルドのたびに許可が外れるので、`flutter build macos --debug && ./tool/sign_debug.sh` で Apple Development 証明書で署名し直すと許可が保たれる。文字入力は日本語入力がオンだと変換されるので英数字向け。
