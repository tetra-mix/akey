# レンダー

README などで使っている製品画像（Blender Cycles）と、その生成スクリプト。

| ファイル | 内容 |
|---|---|
| `akey_hero.png` | 斜めから見た外観 |
| `akey_exploded.png` | 分解図（キーキャップ／スイッチ／ケース／基板／Atom） |
| `akey_led.png` | LED 点灯 |
| `akey_top.png` | 上面 |

## スクリプト（`scripts/`）

- `scene.py` … シーンを組んでレンダーする Blender スクリプト。`bpy` モジュール（`pip install bpy`）入りの Python で `python scene.py <shot> <out.png> [samples] [res_x] [res_y]`（shot は `hero` / `exploded` / `led` / `top`）
- `wrl2npz.py` … KiCad の VRML（キースイッチの 3D モデル）を、色ごとのメッシュとして npz に変換する
- `keycap.scad` … キーキャップの形状（OpenSCAD、[KeyV2](https://github.com/rsheldiii/KeyV2) を使用）

入力ファイル（基板の glTF、M5Atom の公式 STL、キーキャップの STL など）のパスは作成時の環境のもの（`/home/user/...`）なので、使うときは書き換える。
座標は `case/check_fit.py` と同じで、基板の中心が原点、z = 0 が基板の裏面。
