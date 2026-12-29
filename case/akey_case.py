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

# --- Cherry MX（はんだ付け済みのスイッチに上からかぶせる）
PLATE_T = 1.5          # 上面の板厚
PLATE_TOP = 5.0        # ケース上面 〜 PCB 上面（= スイッチのつばの下面の高さ）
SW_FLANGE = 15.6       # スイッチのつばの外形（KiSwitch の 3D モデルで 15.60 角）
SW_GAP = 0.3           # つばと開口の隙間（片側）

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

# --- 上面の開口。スイッチのつばと、-Y 側に並ぶ R1・C1・D2 をまとめて 1 つの穴で通す
OPEN_HALF = SW_FLANGE / 2 + SW_GAP   # = 8.1（-X, +X, +Y 側）
OPEN_YMIN = -11.0                    # 部品側（部品の中心は Y = -9.4）

# --- 基板への固定。四隅の柱が基板の上面に当たり、左右の壁の爪が基板の裏にかかる
POST_XY = 9.2          # 柱の内側の角（|X|, |Y| がこれより外。部品・はんだは 9.0 より内側）
POST_GAP = 0.05        # 柱の下面と基板上面の隙間
CLIP_CATCH = 0.4       # 爪が基板の縁より内側に入る量（片側）
CLIP_L = 6.0           # 爪の長さ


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

    # 上面の開口
    y0, y1 = OPEN_YMIN, OPEN_HALF
    opening = (cq.Workplane("XY").workplane(offset=z_plate_bot - 1)
               .center(0, (y0 + y1) / 2)
               .placeSketch(rrect(2 * OPEN_HALF, y1 - y0, 0.5)).extrude(PLATE_T + 2))
    body = body.cut(opening)

    # 四隅の柱（基板の上面で止まる）
    post_bot = PCB_T + POST_GAP
    outline = (cq.Workplane("XY").workplane(offset=post_bot)
               .placeSketch(rrect(inner_w + 0.2, inner_w + 0.2, inner_r + 0.1)).extrude(z_plate_bot - post_bot + 0.1))
    size = inner_w / 2 + 1 - POST_XY
    c = POST_XY + size / 2
    posts = (cq.Workplane("XY").workplane(offset=post_bot)
             .pushPoints([(c, c), (-c, c), (c, -c), (-c, -c)])
             .rect(size, size).extrude(z_plate_bot - post_bot + 0.1)).intersect(outline)
    body = body.union(posts)

    # 左右の爪。上下とも斜面なので、押せばかぶさり、強く引けば外れる（上面を下にした印刷でもサポート不要）
    wall = inner_w / 2
    tip = PCB_W / 2 - CLIP_CATCH
    d = wall - tip
    z_tip = -0.55
    for sx in (1, -1):
        clip = (cq.Workplane("XZ", origin=(0, CLIP_L / 2, 0))
                .polyline([(sx * (wall + 0.1), z_tip + d), (sx * wall, z_tip + d), (sx * tip, z_tip),
                           (sx * (wall - 0.05), WALL_BOTTOM + 0.05), (sx * (wall + 0.1), WALL_BOTTOM + 0.31)])
                .close().extrude(CLIP_L))
        body = body.union(clip)
    return body


if __name__ == "__main__":
    case = build()
    cq.exporters.export(case, os.path.join(HERE, "akey_case.step"))
    cq.exporters.export(case, os.path.join(HERE, "akey_case.stl"), tolerance=0.01, angularTolerance=0.1)
    bb = case.val().BoundingBox()
    print("bbox X %.2f..%.2f Y %.2f..%.2f Z %.2f..%.2f" % (bb.xmin, bb.xmax, bb.ymin, bb.ymax, bb.zmin, bb.zmax))
    print("volume %.1f mm3" % case.val().Volume())
