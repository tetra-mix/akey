# AKey — キースイッチ型スマートキーホルダー

<p align="center">
  <img src="renders/akey_hero.png" alt="AKey の外観（M5Atom の上にケースとキースイッチを重ねたもの）" width="720">
</p>

「持ち歩ける、プログラマブルな 1 キー」。
MX 互換のキースイッチ 1 個と RGB LED を載せた小さな基板を M5Stack Atom の背面に挿し、BLE で Mac につなぐ。
キーを押してアプリや URL を開いたり、Mac 上のプログラムから LED を光らせたり、キー操作を外部プログラムで受け取ったりできる。

- **ハードウェア**: M5Atom 背面ヘッダーに直接挿す 22 x 22 mm のキースイッチ基板（KiCad 9）と、3D プリントのケース。部品代は 1 台あたり約 2,700 円
- **ファームウェア**: ESP32（Arduino）。単押し・ダブルクリック・長押しを判定し、BLE GATT で通知
- **コンパニオンアプリ**: Flutter 製の macOS アプリ。キー操作へのアクション割り当て、LED 制御、ローカル API（HTTP / WebSocket）
- **外部連携**: Python クライアントと、Claude Code のフックで「作業完了で LED が光る」例

| | | |
|:---:|:---:|:---:|
| <img src="renders/akey_exploded.png" alt="分解図" width="240"> | <img src="renders/akey_led.png" alt="LED 点灯" width="320"> | <img src="renders/akey_top.png" alt="上面" width="240"> |
| 分解図（キーキャップ／スイッチ／ケース／基板／Atom） | LED 点灯 | 上面 |

> 画像は KiCad・CadQuery のモデルから Blender で作ったレンダーです（[renders/scripts](renders/scripts)）。

## 構成

```
akey/
├── firmware/akey/          ESP32 ファームウェア（Arduino）
├── app/                    コンパニオンアプリ（Flutter / macOS）
├── electric/               M5Atom 用キースイッチ基板（KiCad 9）とガーバー
├── case/                   3D プリント用ケース（CadQuery / STEP / STL）
├── bom/akey_bom.csv        部品表
├── renders/                製品レンダーと Blender のシーンスクリプト
├── docs/
│   ├── protocol.md         BLE GATT 仕様（ファーム ⇄ アプリ）
│   ├── api.md              ローカル API 仕様（アプリ ⇄ 外部プログラム）
│   └── images/             基板・回路図の画像
└── examples/
    ├── python/             API クライアント（標準ライブラリのみ）
    └── claude-code/        コーディングエージェント連携の例
```

```
[キースイッチ + LED 基板]──[M5Atom (ESP32)]  ⇄ BLE ⇄  [コンパニオンアプリ (macOS)]  ⇄ HTTP / WebSocket (127.0.0.1) ⇄  [外部プログラム]
                                                          │
                                                          └─ アプリ起動・URL オープン・音楽再生・キー入力
```

## ハードウェア

### キースイッチ基板（`electric/`）

<p align="center">
  <img src="docs/images/akey_atom_switch_pcb.png" alt="基板の表面（左）と裏面（右）" width="720">
</p>

M5Atom（Atom Lite / AtomS3）の背面ヘッダーに直接挿す、キースイッチ 1 個と RGB LED 1 個の基板。

- 外形 22 x 22 mm・角 R2・2 層・板厚 1.6 mm。外形の中心は Atom 背面のネジ穴（= Atom 本体の中心）
- 手はんだ前提で、表面実装は LED（SK6812MINI-E、裏面に逆実装）だけ。ほかはスルーホール
- キーは Atom: G22 / AtomS3: G5、LED は Atom: G23 / AtomS3: G7
- LED は 5V からダイオード 1 本を通した約 4.1〜4.4V で駆動し、ESP32 の 3.3V 信号でも確実に受けられるようにしている
- ERC 違反 0、DRC エラー 0（kicad-cli 9.0.6）

<p align="center">
  <img src="docs/images/akey_atom_switch_sch.png" alt="回路図" width="720">
</p>

回路の詳細、LED の電源設計、フットプリントやヘッダー位置の出典は [electric/README.md](electric/README.md) を参照。
JLCPCB にそのまま出せるガーバーは `electric/jlcpcb/production_files/GERBER-akey_atom_switch.zip`。

### ケース（`case/`）

外形は Atom より片側 0.2 mm 大きい 24.4 x 24.4 mm・角 R3.2 で、上面がスイッチのプレートを兼ねる。
スイッチはプレートに、基板はスイッチに、基板はヘッダーで Atom に固定されるので、ネジも接着剤も要らない。
高さ 7.9 mm、材料は PLA で約 2 g。上面を下にすればサポートなしで印刷できる。

寸法の出典や組み立て時の注意は [case/README.md](case/README.md) を参照。

### 部品表（BOM）

1 台分。価格は 2026 年 11 月時点の目安（未確認・送料別）。詳細は [bom/akey_bom.csv](bom/akey_bom.csv)。

| リファレンス | 部品 | 型番・仕様 | 数量 | 目安 |
|---|---|---|:---:|---:|
| D1 | フルカラー LED | SK6812MINI-E（裏面に逆実装） | 1 | 30 円 |
| D2 | 小信号ダイオード | 1N4148（DO-35、立て実装） | 1 | 10 円 |
| R1 | 抵抗 | 330Ω 1/4W 以下の小型（DIN0204、立て実装） | 1 | 1 円 |
| C1 | セラミックコンデンサ | 100nF 50V（リード P2.5 mm） | 1 | 10 円 |
| J1 / J2 | ピンヘッダー（オス） | 1x05 / 1x04、2.54 mm | 各 1 | 35 円 |
| SW1 | キースイッチ | MX 互換・PCB マウント・**LED 窓付き** | 1 | 80 円 |
| — | プリント基板 | 22 x 22 mm 2 層（JLCPCB、5 枚〜） | 1 | 400 円 |
| — | マイコン | M5Stack Atom Lite または AtomS3 | 1 | 2,000 円 |
| — | キーキャップ | MX 互換 1u（LED を透かすなら半透明） | 1 | 100 円 |
| — | ケース | `case/akey_case.stl` を 3D プリント | 1 | 10 円 |
| — | USB-C ケーブル | データ通信対応 | 1 | 手持ち |
| | | | **合計** | **約 2,700 円** |

## 作り方

### 1. 基板を発注する

`electric/jlcpcb/production_files/GERBER-akey_atom_switch.zip` を JLCPCB などにアップロードする（2 層・1.6 mm・既定の設定でよい）。
KiCad で開き直す場合は `electric/akey_atom_switch.kicad_pro`。

### 2. ケースを印刷する

`case/akey_case.stl` を、上面を下にしてサポートなしで印刷する。
寸法を変えたいときは `case/akey_case.py`（CadQuery）を編集して `python case/akey_case.py` で STEP / STL を書き出し直す。

### 3. 組み立てる

1. 基板の表面に R1・C1・D2、裏面に D1（LED）と J1・J2（ピンヘッダー）をはんだ付けする。ヘッダーのピンは上面側で短く切る。R1・D2 は基板に密着させ、基板上面から 5 mm 以下に収める
2. スイッチをケースの上から 14 mm の穴に押し込み、爪をかける（スイッチのはんだ付けより先に入れる）
3. ケースの下から基板を入れ、スイッチのピンを通す。LED 窓が USB-C 側（部品が並ぶ側）を向く
4. 裏からスイッチのピンをはんだ付けする
5. USB-C とケースの部品側が同じ向きになるように、Atom の背面ヘッダーに挿す
6. キーキャップを付ける

### 4. ファームウェアを書き込む

この基板を使う場合は、`firmware/akey/board_config.h` で キーを G22（AtomS3 は G5）、LED を G23（AtomS3 は G7）にし、LED の種類を `AKEY_LED_RGB` にしてから書き込む。
書き込み方は次の「ファームウェア」の節を参照。

### 5. アプリで接続する

コンパニオンアプリを起動し、「デバイス」画面で `AKey-XXXX` を選んで接続する。

---

## ファームウェア（`firmware/akey/`）

### 対応ボード

上の基板を使わず、キースイッチを直接配線して試すこともできる。

| ボード | Arduino のボード名 | キースイッチの接続先（初期値） | LED |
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

必要なもの: Arduino IDE 2.x、または arduino-cli。ボードマネージャで **esp32 by Espressif Systems 3.x** を入れる。外部ライブラリは不要（画面付きの AtomS3 のみ M5GFX が必要）。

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

## コンパニオンアプリ（`app/`、macOS）

必要なもの: Flutter 3.32 以上、Xcode、CocoaPods。

```sh
cd app
./tool/setup_macos.sh    # 初回のみ: macOS プロジェクト生成と Bluetooth 権限などの設定
flutter run -d macos
```

`setup_macos.sh` は macOS のプロジェクトファイル生成、Bluetooth の entitlement 追加、App Sandbox の無効化（`open` コマンドでアプリや URL を開くため）、ウィンドウを閉じても終了しない設定を行う。
初回起動時に Bluetooth の使用許可を求められるので許可する。テストは `flutter test`。

### 画面

| 画面 | 内容 |
|---|---|
| デバイス | 検索・接続・切断、接続状態の表示、デバイス設定（ダブルクリック判定時間・長押し時間・LED の明るさ）、仮想デバイス |
| アクション | 単押し・ダブルクリック・長押しに「アプリを開く」「URL を開く」「音楽の再生/一時停止」「キーを押す（cmd+c など）」「文字を入力する」「マウスをクリック（左・右・ダブル）」を割り当て。テスト実行 |
| LED | 色・点灯/点滅/呼吸・周期・回数の手動設定、「次の押下で消灯」 |
| 開発者 | API の URL・トークン（表示/コピー/再生成）、試せる curl コマンド、イベントログ |

一度接続したデバイスは記憶し、次回起動時や切断時に自動で再接続する。
「デバイス」画面の **仮想デバイスに接続** を押すと、実機なしで同じ動作を試せる。

アプリ内部のモジュール:

| モジュール | ファイル |
|---|---|
| Device Manager | `app/lib/src/core/device_manager.dart` |
| BLE Transport（＋仮想デバイス） | `app/lib/src/transport/` |
| Event Manager | `app/lib/src/core/events.dart` |
| Action Engine | `app/lib/src/core/action_engine.dart` |
| LED Controller | `app/lib/src/core/led_controller.dart` |
| Local API Server | `app/lib/src/api/local_api_server.dart` |
| Settings Manager | `app/lib/src/core/settings.dart` |
| Platform Adapter | `app/lib/src/platform/platform_adapter.dart` |

## 外部プログラムから使う

アプリが起動すると `~/.akey/api.json` に API の URL とトークンが書き出される（パーミッション 600）。
API は 127.0.0.1 のみで待ち受け、トークン必須、ブラウザ（Origin 付き）と不正な Host のリクエストは拒否する。

```sh
cd examples/python
python3 akey_client.py status                                  # 状態
python3 akey_client.py led blink '#00ff00' --clear-on-press    # LED を緑で点滅（押したら消える）
python3 akey_client.py off                                     # 消灯
python3 akey_client.py listen                                  # ボタンイベントを受け取る
python3 button_to_command.py                                   # イベントを受けて独自処理をする例
```

API の詳細は [docs/api.md](docs/api.md)、BLE の仕様は [docs/protocol.md](docs/protocol.md)、
Claude Code との連携（作業完了で LED が光り、キーを押して確認）は [examples/claude-code](examples/claude-code/README.md)。

## 設計上の判断

| 項目 | 扱い |
|---|---|
| GATT 仕様 | [docs/protocol.md](docs/protocol.md) で定義（独自サービス 1 つ・Characteristic 4 つ） |
| ジェスチャー判定 | ファームウェアで判定（単押し・ダブルクリック・長押し）。生の押下/解放も送るので外部で独自判定も可能。ダブルクリック判定は 250ms、0 にすると単押しが遅延なしになる |
| 複数プログラムの LED 制御 | 最後に書いたものが有効。変更は WebSocket で全クライアントに通知 |
| LED 状態の同期 | アプリが状態を保持し、接続・再接続時に書き直す |
| 複数の接続先 | 同時接続は 1 台。切断されるとすぐ再アドバタイズ |

## 制約と今後

- 動作確認は macOS のみ。Windows / Android 対応は Platform Adapter を追加する（BLE ライブラリ universal_ble は両方に対応）
- 接続先ごとのアクション設定、通知連携、複数デバイスは未実装
- メニューバー常駐やログイン時の自動起動は未実装（ウィンドウを閉じての常駐はできる）
- 「音楽の再生/一時停止」は Music.app / Spotify を AppleScript で操作する。初回に macOS が操作の許可を求める
- 「キーを押す」「文字を入力する」「マウスをクリック」はアクセシビリティの許可が必要（システム設定 → プライバシーとセキュリティ → アクセシビリティで akey_companion を許可）。開発版はビルドのたびに許可が外れるので、`flutter build macos --debug && ./tool/sign_debug.sh` で Apple Development 証明書で署名し直すと許可が保たれる。文字入力は日本語入力がオンだと変換されるので英数字向け
- 基板: スイッチ中心の穴が Atom のネジ穴に重なるため、ネジ止めはできない（ヘッダーで固定）
- ケース: Atom 背面と基板の間隔は実物で未確認。すき間が気になる場合は `case/akey_case.py` の `ATOM_SINK_MAX` を実測値に合わせて書き出し直す
