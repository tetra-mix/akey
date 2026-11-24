"""AKey M5Atom キースイッチ基板用ケース（CadQuery）。

    pip install cadquery
    python case/akey_case.py          # case/akey_case.step と case/akey_case.stl を書き出す

座標（mm）: 原点は基板中心（= キースイッチ中心 = Atom 背面のネジ穴中心）。
X は KiCad の x と同じ向き、Y は KiCad の y と逆（上面から見て上が +Y）、Z は基板の裏面を 0 として上向き。
Atom の USB-C がある側が -Y（R1・C1・D2 が並ぶ側）。

寸法の出典は case/README.md を参照。
"""
import os

import cadquery as cq

HERE = os.path.dirname(os.path.abspath(__file__))

# --- M5Atom 本体（M5Stack 公式 M5_Hardware の Atom-Lite / AtomS3 / Atom-Matrix STL から計測）
ATOM_W = 24.0          # 外形 24 x 24
ATOM_R = 3.0           # 縦の角の R

# --- 基板（electric/akey_atom_switch.kicad_pcb）
PCB_W = 22.0
PCB_R = 2.0
PCB_T = 1.6

# --- Cherry MX（プレートマウント）
PLATE_T = 1.5          # 板厚 1.5 ±0.1
PLATE_TOP = 5.0        # プレート上面 〜 PCB 上面
SW_CUTOUT = 14.0       # 14.0 ±0.05。FDM で穴が縮んで入らないときは 14.1 にする

# --- ケース
FIT = 0.2              # 基板外周とケース内壁の隙間（片側）
EDGE_FILLET = 0.8      # 上面の外周の丸め
BOTTOM_CHAMFER = 0.3   # 下端の外周の面取り
# Atom 背面とケース下端の位置関係:
#   ピンヘッダーの樹脂（2.5 mm）が Atom 背面に乗ると、基板裏面は Atom 背面から 2.5 mm。
#   Atom 背面のヘッダー穴は樹脂より広く（約 2.75 x 11 / 13 mm）、穴の縁の殻は 1.0 mm 厚なので、
#   樹脂が穴に沈むと最小 1.5 mm まで近づく。どちらでもヘッダーが奥まで刺さるよう、
#   ケース下端は「最小 1.5 mm − 余裕 0.2 mm」= 基板裏面から 1.3 mm 下までにする。
HEADER_SPACER = 2.5
ATOM_SINK_MAX = 1.0
BOTTOM_CLEAR = 0.2
WALL_BOTTOM = -(HEADER_SPACER - ATOM_SINK_MAX - BOTTOM_CLEAR)   # = -1.3

# --- 上面側の背の高い部品の逃げ（KiCad の 3D モデルの外形 + 片側 0.4 mm）
#   (X0, X1, Y0, Y1, 通し穴か)
PART_MARGIN = 0.4
PARTS = {
    "R1": (-7.40, -3.81, -10.20, -8.60, True),    # DIN0204 立て実装（モデル高さ PCB 上面 + 6.6）
    "C1": (-2.10, 0.90, -10.20, -8.60, False),    # ディスク 3.0 mm（同 + 3.1）
    "D2": (2.29, 6.09, -10.41, -8.39, True),      # DO-35 立て実装（同 + 5.75）
}
POCKET_SKIN = 0.6      # 通し穴にしない逃げで残す上面の厚さ


def rrect(w, h, r):
    return cq.Sketch().rect(w, h).vertices().fillet(r)


def build():
    z_top = PCB_T + PLATE_TOP
    z_plate_bot = z_top - PLATE_T
    height = z_top - WALL_BOTTOM

    inner_w = PCB_W + 2 * FIT
    inner_r = PCB_R + FIT

    body = (cq.Workplane("XY").workplane(offset=WALL_BOTTOM)
            .placeSketch(rrect(ATOM_W, ATOM_W, ATOM_R)).extrude(height))
    body = body.faces(">Z").edges().fillet(EDGE_FILLET)
    body = body.faces("<Z").edges().chamfer(BOTTOM_CHAMFER)

    # 基板・ヘッダーが入る空間（下から開いている）
    cavity = (cq.Workplane("XY").workplane(offset=WALL_BOTTOM - 1)
              .placeSketch(rrect(inner_w, inner_w, inner_r)).extrude(z_plate_bot - WALL_BOTTOM + 1))
    body = body.cut(cavity)

    # スイッチの穴（角は仕様の R0.3 以下）
    sw = (cq.Workplane("XY").workplane(offset=z_plate_bot - 1)
          .placeSketch(rrect(SW_CUTOUT, SW_CUTOUT, 0.3)).extrude(PLATE_T + 2))
    body = body.cut(sw)

    # 部品の逃げ
    for name, (x0, x1, y0, y1, through) in PARTS.items():
        x0 -= PART_MARGIN; x1 += PART_MARGIN; y0 -= PART_MARGIN; y1 += PART_MARGIN
        y0 = max(y0, -inner_w / 2 + 0.01)
        top = z_top + 1 if through else z_top - POCKET_SKIN
        cut = (cq.Workplane("XY").workplane(offset=z_plate_bot - 0.01)
               .center((x0 + x1) / 2, (y0 + y1) / 2)
               .placeSketch(rrect(x1 - x0, y1 - y0, 0.5)).extrude(top - z_plate_bot + 0.01))
        body = body.cut(cut)
    return body


if __name__ == "__main__":
    case = build()
    cq.exporters.export(case, os.path.join(HERE, "akey_case.step"))
    cq.exporters.export(case, os.path.join(HERE, "akey_case.stl"), tolerance=0.01, angularTolerance=0.1)
    bb = case.val().BoundingBox()
    print("bbox X %.2f..%.2f Y %.2f..%.2f Z %.2f..%.2f" % (bb.xmin, bb.xmax, bb.ymin, bb.ymax, bb.zmin, bb.zmax))
    print("volume %.1f mm3" % case.val().Volume())
