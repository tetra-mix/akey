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

# --- 基板（electric/akey_atom_switch.kicad_pcb）
PCB_W = 22.0
PCB_R = 2.0
PCB_T = 1.6

# --- Cherry MX（プレートマウント）
PLATE_T = 1.5          # 板厚 1.5 ±0.1
PLATE_TOP = 5.0        # プレート上面 〜 PCB 上面
SW_CUTOUT = 14.1       # 規格は 14.0 ±0.05。FDM で穴が縮む分を見て 14.1（これより広げると爪がかかりにくい）
SW_LEAD_IN = 0.3       # 穴の上の縁の面取り（1 層目のつぶれでも引っかからないように。スイッチのつばで隠れる）

# --- ケース
FIT = 0.4              # 基板外周とケース内壁の隙間（片側）
WALL = 0.8             # 側壁の厚さ（ノズル 0.4 mm で 2 周）。外形は 22 + 2 x (0.4 + 0.8) = 24.4 mm
EDGE_FILLET = 0.8      # 上面の外周の丸め
BOTTOM_CHAMFER = 0.2   # 下端の外周の面取り
BOTTOM_LEAD_IN = 0.3   # 下端の内周の面取り（基板を入れるときの誘い込み）
# Atom 背面とケース下端の位置関係:
#   ピンヘッダーの樹脂（2.5 mm）が Atom 背面に乗ると、基板裏面は Atom 背面から 2.5 mm。
#   Atom 背面のヘッダー穴は樹脂より広く（約 2.75 x 11 / 13 mm）、穴の縁の殻は 1.0 mm 厚なので、
#   樹脂が穴に沈むと最小 1.5 mm まで近づく。どちらでもヘッダーが奥まで刺さるよう、
#   ケース下端は「最小 1.5 mm − 余裕 0.2 mm」= 基板裏面から 1.3 mm 下までにする。
HEADER_SPACER = 2.5
ATOM_SINK_MAX = 1.0
BOTTOM_CLEAR = 0.2
WALL_BOTTOM = -(HEADER_SPACER - ATOM_SINK_MAX - BOTTOM_CLEAR)   # = -1.3

# --- 上面側の部品（R1・C1・D2）の逃げ。1 本の通し穴にまとめる (X0, X1, Y0, Y1)
#   3 部品とも中心は Y = -9.4。KiCad のモデルより太い実物（1/4W 抵抗 Φ2.3 前後、
#   厚さ 2.5 mm 前後の積層セラミック）でも通る幅にする。
#   スイッチの穴との間に残る帯（約 0.95 mm）は爪がかかる所なので、内側へはこれ以上広げない。
PART_SLOT = (-8.2, 7.0, -11.0, -8.0)


def rrect(w, h, r):
    return cq.Sketch().rect(w, h).vertices().fillet(r)


def build():
    z_top = PCB_T + PLATE_TOP
    z_plate_bot = z_top - PLATE_T
    height = z_top - WALL_BOTTOM

    inner_w = PCB_W + 2 * FIT
    inner_r = PCB_R + FIT
    outer_w = inner_w + 2 * WALL
    outer_r = inner_r + WALL

    body = (cq.Workplane("XY").workplane(offset=WALL_BOTTOM)
            .placeSketch(rrect(outer_w, outer_w, outer_r)).extrude(height))
    body = body.faces(">Z").edges().fillet(EDGE_FILLET)
    body = body.faces("<Z").edges().chamfer(BOTTOM_CHAMFER)

    # 基板・ヘッダーが入る空間（下から開いている）
    cavity = (cq.Workplane("XY").workplane(offset=WALL_BOTTOM - 1)
              .placeSketch(rrect(inner_w, inner_w, inner_r)).extrude(z_plate_bot - WALL_BOTTOM + 1))
    body = body.cut(cavity)
    lead = (cq.Workplane("XY").workplane(offset=WALL_BOTTOM)
            .placeSketch(rrect(inner_w + 2 * BOTTOM_LEAD_IN, inner_w + 2 * BOTTOM_LEAD_IN, inner_r + BOTTOM_LEAD_IN),
                         rrect(inner_w, inner_w, inner_r).moved(cq.Location(cq.Vector(0, 0, BOTTOM_LEAD_IN)))).loft())
    body = body.cut(lead)

    # スイッチの穴（角は仕様の R0.3 以下）
    sw = (cq.Workplane("XY").workplane(offset=z_plate_bot - 1)
          .placeSketch(rrect(SW_CUTOUT, SW_CUTOUT, 0.3)).extrude(PLATE_T + 2))
    body = body.cut(sw)

    lead = (cq.Workplane("XY").workplane(offset=z_top - SW_LEAD_IN)
            .placeSketch(cq.Sketch().rect(SW_CUTOUT, SW_CUTOUT),
                         cq.Sketch().rect(SW_CUTOUT + 2 * SW_LEAD_IN, SW_CUTOUT + 2 * SW_LEAD_IN)
                         .moved(cq.Location(cq.Vector(0, 0, SW_LEAD_IN)))).loft())
    body = body.cut(lead)

    # 部品の逃げ
    x0, x1, y0, y1 = PART_SLOT
    slot = (cq.Workplane("XY").workplane(offset=z_plate_bot - 1)
            .center((x0 + x1) / 2, (y0 + y1) / 2)
            .placeSketch(rrect(x1 - x0, y1 - y0, 0.5)).extrude(PLATE_T + 2))
    body = body.cut(slot)
    return body


if __name__ == "__main__":
    case = build()
    cq.exporters.export(case, os.path.join(HERE, "akey_case.step"))
    cq.exporters.export(case, os.path.join(HERE, "akey_case.stl"), tolerance=0.01, angularTolerance=0.1)
    bb = case.val().BoundingBox()
    print("bbox X %.2f..%.2f Y %.2f..%.2f Z %.2f..%.2f" % (bb.xmin, bb.xmax, bb.ymin, bb.ymax, bb.zmin, bb.zmax))
    print("volume %.1f mm3" % case.val().Volume())
