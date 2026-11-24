# AKey M5Atom キースイッチ基板（KiCad 9）

M5Atom の背面ヘッダーに直接挿す、キースイッチ 1 個と RGB LED 1 個の基板。ケースに収めやすいよう、基板は 22 x 22 mm・角 R2 mm（Atom 本体 24 x 24 mm よりひと回り小さい）にしている。外形の中心は Atom 背面のネジ穴（= Atom 本体の中心）。

- `akey_atom_switch.kicad_pro` … プロジェクト（回路図・基板）
- `tools/gen_sch.py`, `tools/gen_pcb.py` … 回路図と基板を生成したスクリプト（作り直すときだけ使う）

## 回路

手はんだで組む前提で、表面実装は LED（SK6812MINI-E）だけにしている。

| 部品 | 品名・フットプリント | 接続 |
|---|---|---|
| SW1 | MX 互換キースイッチ（PCB マウント） | J1-2（Atom: G22 / AtomS3: G5）と GND。ファームは `INPUT_PULLUP` で押すと LOW なので外付け抵抗なし |
| D1 | SK6812MINI-E（裏面に逆実装、`akey:SK6812MINI-E_ReverseMount_HandSolder`） | DIN ← R1 ← J1-4（Atom: G23 / AtomS3: G7）、VDD = VLED |
| D2 | 1N4148（DO-35、立て実装） | 5V（J2-3）→ VLED |
| R1 | 330Ω 1/4W 以下の小型（DIN0204、立て実装） | データ線の直列抵抗 |
| C1 | 100nF セラミック（ディスク 2.5 mm ピッチ） | VLED と GND の間 |
| J1 / J2 | 2.54 mm オスピンヘッダー 1x05 / 1x04 | 裏面。Atom の背面ヘッダーに挿す |

### LED の電源をダイオード経由の 5V にした理由

SK6812MINI-E のデータシート（OPSCO Rev.04）は、電源電圧を 3.7〜5.5V、入力の H レベルを 0.7 × VDD 以上としている。

- 3V3 給電は電源電圧の範囲外になる
- 5V 給電だと H レベルが 3.5V 以上になり、ESP32 の 3.3V 信号では足りない
- そこで 5V からダイオード 1 本（約 0.6〜0.9V 低下）を通して VLED を約 4.1〜4.4V にし、H レベルを約 2.9〜3.1V まで下げている

USB の 5V が低め（4.75V など）だと VLED は 4V を切り、H レベルの余裕も小さくなる点に注意。

### SK6812MINI-E のフットプリント

`lib/akey.pretty/SK6812MINI-E_ReverseMount_HandSolder.kicad_mod`。データシート（[OPSCO SK6812MINI-E Rev.04](https://akizukidenshi.com/goodsaffix/sk6812mini-e.pdf)）の 4〜6 章に合わせている。

- ピン: 1 VDD、2 DOUT、3 GND、4 DIN（標準ライブラリの SK6812MINI とは番号が違うので、記号も `lib/akey.kicad_sym` に作った）
- パッド: 推奨パターンは幅 0.82 mm、長さ 1.8 mm、ピッチ 1.50 mm。手はんだ用に外側へ伸ばして長さ 2.2 mm（中心から 1.95〜4.15 mm。リードの先端は 2.94 mm なので、はんだごてを当てる余地が約 1.2 mm ある）
- 穴: 本体 3.2 x 2.8 mm に片側 0.1 mm 足した 3.4 x 3.0 mm。パッドと穴の間は 0.25 mm（`akey_atom_switch.kicad_dru` でこの部品だけ縁との間隔を 0.2 mm まで許している）
- 裏面に置き、レンズを穴から上面へ向ける。上面から見て 1 番（VDD）の位置は裏面シルクの印で確認する

## ヘッダーの位置（出典）

M5Stack 公式リポジトリ [m5stack/M5_Hardware](https://github.com/m5stack/M5_Hardware) の `Common/Atomic_Type_A`（Atomic ベース共通の外形とフットプリント）から読み取った。

- `Structures/Atomic_Type_A.dxf` / `.jpg`: 2 列の間隔 15.24 mm（中心から ±7.62 mm）、ピッチ 2.54 mm。基準は Atom 背面中央のネジ穴（Φ4.2）
- `Footprints/Atomic_Type_A.PcbDoc`（Atomic TF-Card ベース）のパッドとネット: 5 ピン列 = +3.3V / GPIO / MOSI / CLK / MISO、4 ピン列 = GPIO / GPIO / +5VIN / GND
- 公式ドキュメントの TF-Card ベースの SPI ピン（Atom: MOSI G19, CLK G23, MISO G33 / AtomS3: MOSI G6, CLK G7, MISO G8）と突き合わせて、5 ピン列を 3V3, G22, G19, G23, G33（AtomS3: 3V3, G5, G6, G7, G8）と確定

Atomic ベースは Atom の背面側から見た配置なので、Atom を裏に挿すこの基板では左右を反転している（上面から見て 5 ピン列が左）。
4 ピン列の 1・2 番がどちらの GPIO か（G21/G25）は資料から確定できなかったが、この基板では使わない。

## 組み立てと制約

- ヘッダー列（±7.62 mm）とスイッチの下ハウジング（14 mm 角）は約 0.2 mm 重なる。ピンヘッダーは上面側で短く切り、はんだを薄く盛る
- SK6812MINI-E はスイッチの LED 窓の真下（中心から 5.08 mm、ピンと反対側）の穴に、裏から入れてはんだ付けする。光を通すため、LED 窓のあるスイッチを使う
- R1・C1・D2 はスイッチ下ハウジング（14 mm 角）の外、下端の帯（中心から 9.4 mm）に立てて並べている。キーキャップ（1u）の縁の下にかかるので、背が高すぎる場合は押し込んだキーキャップと当たらないか確かめ、必要なら部品を寝かせる
- GND ベタは両面
- 裏面は Atom と向き合うので、スルーホール部品のリードは裏面で短く切る
- スイッチ中心の穴が Atom のネジ穴の位置に重なるため、ネジ止めはできない（ヘッダーで固定）

## ファームの変更

この基板を使うには `firmware/akey/board_config.h` で、キーを G22（AtomS3 は G5）、LED を G23（AtomS3 は G7）にし、LED の種類を `AKEY_LED_RGB` にする。

## チェック結果（kicad-cli 9.0.6）

- ERC: 違反 0
- DRC: エラー 0、未配線 0、回路図との不一致 0。警告 7（すべてシルクがパッドにかかって切れるもの。スイッチとヘッダーの外形シルク）
