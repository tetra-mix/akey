"""ケースと基板・M5Atom の干渉チェック。

    pip install cadquery trimesh manifold3d rtree
    kicad-cli pcb export step --subst-models -o /tmp/board.step electric/akey_atom_switch.kicad_pcb
    curl -LO https://raw.githubusercontent.com/m5stack/M5_Hardware/master/Products/C008_Atom-Lite/Structures/Atom-Lite.stl
    python case/check_fit.py /tmp/board.step Atom-Lite.stl

基板の STEP（KiCad の座標、基板中心 = (100, 100)）とケースの座標を合わせ、
Atom は基板裏面から 3.2 mm（実物の写真から測った間隔）と 3.0 mm（ケースの下端が Atom に当たる位置）の 2 通りで置いて、
重なりの体積と最小の隙間を表示する。
"""
import os
import sys

import cadquery as cq
import numpy as np
import trimesh

HERE = os.path.dirname(os.path.abspath(__file__))


def main(board_step, atom_stl):
    case = trimesh.load(os.path.join(HERE, "akey_case.stl"))
    assert case.is_watertight
    pq = trimesh.proximity.ProximityQuery(case)

    print("[基板と部品]  (KiCad の 3D モデル)")
    for v in cq.importers.importStep(board_step).solids().vals():
        if v.Volume() < 0.5:
            continue
        vt, tr = v.tessellate(0.02, 0.2)
        m = trimesh.Trimesh([(p.x - 100, p.y + 100, p.z) for p in vt], tr)
        hull = m.convex_hull
        inter = case.intersection(hull).volume
        clear = -pq.signed_distance(m.sample(4000)).max()
        lo, hi = m.bounds
        print("  X %6.2f..%6.2f Y %6.2f..%6.2f Z %6.2f..%6.2f  重なり %.3f mm3  最小隙間 %.2f mm"
              % (lo[0], hi[0], lo[1], hi[1], lo[2], hi[2], inter, clear))

    print("[M5Atom]  (公式 STL。Atom 背面を -gap に置く)")
    atom = trimesh.load(atom_stl)
    parts = [p for p in atom.split(only_watertight=False) if abs(p.bounds[0][0] + 12) < 0.1]
    for gap in (3.2, 3.0):
        T = np.eye(4); T[0, 0] = -1; T[2, 2] = -1; T[2, 3] = -30 - gap   # Atom 背面 (z=-30) を Z=-gap へ
        inter = 0.0
        for p in parts:
            q = p.copy(); q.apply_transform(T)
            inter += case.intersection(q).volume
        print("  gap %.1f mm: 重なり %.3f mm3、ケース下端と Atom 背面の隙間 %.2f mm"
              % (gap, inter, case.bounds[0][2] + gap))


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
