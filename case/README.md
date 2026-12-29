# AKey M5Atom キースイッチ基板用ケース

`electric/` の基板（22 x 22 mm）と MX 互換スイッチを覆い、M5Atom の背面にそのまま重なる 3D プリント用ケース。

- `akey_case.py` … CadQuery のパラメトリックソース。`python case/akey_case.py` で STEP と STL を書き出す
- `akey_case.step` / `akey_case.stl` … 書き出したモデル（単位 mm）
- `check_fit.py` … 基板（KiCad の 3D モデル）と M5Atom（公式 STL）との干渉チェック

## 形

外形は 24.4 x 24.4 mm・縦の角 R3.2 の筒（Atom の 24 x 24 mm・R3 より片側 0.2 mm 大きい）。
スイッチを基板にはんだ付けしたあとで、上からかぶせる。
四隅の柱が基板の上面に当たって止まり、左右の内壁の爪が基板の裏にかかるので、ネジや接着は要らない。

- 高さ 7.9 mm（基板裏面から下へ 1.3 mm、上へ 6.6 mm）
- 下面は開いていて、Atom の背面に載る。Atom の側面（USB-C、Grove、ボタン）には一切かからない
- 内壁は 22.8 x 22.8 mm・R2.4（基板との隙間は片側 0.4 mm）、壁厚 0.8 mm。下端の内側に 0.3 mm の面取り
- 上面の開口は 16.2 x 19.1 mm。スイッチのつば（15.6 mm 角、片側 0.3 mm の隙間）と、USB-C がある側（-Y）に並ぶ R1・C1・D2 をまとめて通す
- 爪は左右に 1 つずつ（長さ 6 mm、基板の縁に片側 0.4 mm かかる）。斜面なので、強く引けば外せる

## 寸法の出典

| 値 | 出典 |
|---|---|
| Atom 外形 24 x 24 mm、角 R3、背面のヘッダー穴の位置、USB-C・Grove の向き | M5Stack 公式 [M5_Hardware](https://github.com/m5stack/M5_Hardware) の `Products/C008_Atom-Lite/Structures/Atom-Lite.stl`（AtomS3、AtomS3 Lite、Atom Matrix の STL も外形 24 x 24 mm・R3 で同じ）を計測 |
| Atom 背面のヘッダー穴（約 2.75 x 11 / 13 mm）と、その縁の殻の厚さ 1.0 mm | 同上 |
| 基板 22 x 22 mm・R2・厚さ 1.6 mm、部品位置 | `electric/akey_atom_switch.kicad_pcb` |
| 部品の高さ（R1: 基板上面 + 6.6 mm、D2: + 5.75 mm、C1: + 3.1 mm）、ヘッダー樹脂 2.5 mm | KiCad 9 標準ライブラリの 3D モデル（`kicad-cli pcb export step`） |
| スイッチのつば 15.6 x 15.6 mm、つばの下面〜基板上面 5.0 mm | [KiSwitch](https://github.com/kiswitch/kiswitch) の `SW_Cherry_MX_PCB.wrl` を計測。5.0 mm は Cherry MX のデータシート（[ai03 の要約](https://wiki.ai03.com/books/case-and-plate-design/page/switch-dimensions-and-physical-specifications/revisions/97)）とも一致 |

座標の対応: Atom の STL は背面が z = -30 で、ケースの座標（基板の上面から見た向き）へは x を反転、z を反転して重ねる。
Atom の 5 ピン列の穴は STL の x = +7.6 にあり、反転すると基板の J1（x = -7.62）と一致する。
USB-C は STL の -y 側面で、基板では R1・C1・D2 が並ぶ下端の側になる。

## 決めきれなかった値: Atom 背面と基板の間隔

ピンヘッダーの樹脂（2.5 mm）が Atom の背面に載れば、基板裏面と Atom 背面の間は 2.5 mm。
ただし Atom 背面のヘッダー穴は樹脂より広く、公式 STL にはメスヘッダー本体が入っていないので、樹脂が穴にどこまで沈むかは分からない（最大で殻の厚さ 1.0 mm、間隔 1.5 mm）。

ケースがヘッダーの差し込みを邪魔しないよう、ケースの下端は最小の 1.5 mm から 0.2 mm 余裕を取って、基板裏面から 1.3 mm 下までにしている。
間隔が 2.5 mm なら、ケースと Atom の間に 1.2 mm のすき間が見える。
実物で間隔を測ったら、`akey_case.py` の `ATOM_SINK_MAX` を「2.5 − 実測値」にして書き出し直すと、すき間を 0.2 mm にできる。

## 部品の高さの注意

ケース上面は基板上面から 5.0 mm。KiCad のモデルどおりに R1・D2 を立てると、それぞれ 1.6 mm、0.75 mm ほどケース上面から頭が出る。
ここはキーキャップの縁（中心から約 9 mm）の下にかかるので、押し込んだキーキャップと当たることがある。
R1 と D2 は基板に密着させて立て、上に折り返したリードを寝かせるか、本体を横に倒して、基板上面から 5.0 mm 以下（ケース上面以下）に収めるのが確実。

## 組み立て

1. 基板に R1・C1・D2・スイッチ、裏面に D1（LED）と J1・J2（ヘッダー）をはんだ付けする。ヘッダーのピンは上面側で短く切る
2. キーキャップが付いていれば外す（1u のキーキャップは開口より大きい）
3. ケースの開口が片側に寄っている方を R1・C1・D2（USB-C 側）に合わせ、上からかぶせて、左右の爪がかかるまで押し込む
4. Atom の背面ヘッダーに挿し、キーキャップを付ける

## 印刷

上面を下にしてベッドに置くと、張り出しがなくサポートなしで印刷できる（上面がベッド面になってきれいに仕上がる）。
スイッチのつばが開口に当たるときは `SW_GAP` を増やす。爪が固くて入らないときは `CLIP_CATCH` を減らし、ゆるくて外れるときは増やす。
基板がまだきついときは `FIT` を増やす。壁厚は変わらず、外形がその 2 倍だけ大きくなる。
壁厚 0.8 mm はノズル 0.4 mm で 2 周分。

## 書き出し

```bash
pip install cadquery
python case/akey_case.py
```
