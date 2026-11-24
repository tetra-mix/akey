"""akey_atom_switch.kicad_pcb を生成する。KiCad 同梱の Python で実行する:
/Applications/KiCad/KiCad.app/Contents/Frameworks/Python.framework/Versions/Current/bin/python3 tools/gen_pcb.py

座標は基板中心（= M5Atom 背面のネジ穴中心 = キースイッチ中心）を原点、上面から見て y 下向き [mm]。
ヘッダー位置は M5Stack 公式 M5_Hardware/Common/Atomic_Type_A（Atomic ベースのフットプリント）による。
Atomic ベースは Atom の背面側から見た配置なので、Atom を基板の裏に挿すこの基板では x を反転する。
"""
import os, json, wx, pcbnew
_app = wx.App(False)  # ゾーン塗りつぶしに wx が要る
HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "akey_atom_switch.kicad_pcb")
FP = "/Applications/KiCad/KiCad.app/Contents/SharedSupport/footprints/"
UU = json.load(open(os.path.join(HERE, "sym_uuids.json")))
OX = OY = 100.0
mm = pcbnew.FromMM
def P(x, y): return pcbnew.VECTOR2I(mm(OX + x), mm(OY + y))

b = pcbnew.BOARD()
nets = {}
for n in ["GND", "+5V", "/VLED", "/KEY", "/LED_DATA", "/LED_DIN"]:
    ni = pcbnew.NETINFO_ITEM(b, n); b.Add(ni); nets[n] = ni

nc_names = {"J1": {"1": "Pin_1", "3": "Pin_3", "5": "Pin_5"}, "J2": {"1": "Pin_1", "2": "Pin_2"}, "D1": {"2": "DOUT"}}

def place(lib, name, ref, value, x, y, rot=0, back=False, padnets={}, anchor_pad=None):
    f = pcbnew.FootprintLoad((os.path.join(HERE, "..", "lib", "akey.pretty") if lib == "akey" else FP + lib + ".pretty"), name)
    f.SetReference(ref); f.SetValue(value)
    f.SetFPID(pcbnew.LIB_ID(lib, name))
    f.SetPath(pcbnew.KIID_PATH("/" + UU[ref]))
    f.SetSheetfile("akey_atom_switch.kicad_sch"); f.SetSheetname("/")
    b.Add(f)
    f.SetPosition(P(x, y)); f.SetOrientationDegrees(rot)
    if back: f.Flip(f.GetPosition(), pcbnew.FLIP_DIRECTION_LEFT_RIGHT)
    if anchor_pad:   # 指定パッドが (x, y) に来るように平行移動
        pad = [p for p in f.Pads() if p.GetNumber() == anchor_pad][0]
        f.Move(P(x, y) - pad.GetPosition())
    for p in f.Pads():
        n = padnets.get(p.GetNumber())
        if n is None and p.GetNumber() and p.GetNumber() in nc_names.get(ref, {}):
            n = "unconnected-(%s-%s-Pad%s)" % (ref, nc_names[ref][p.GetNumber()], p.GetNumber())
            if n not in nets:
                ni = pcbnew.NETINFO_ITEM(b, n); b.Add(ni); nets[n] = ni
        if n: p.SetNet(nets[n])
    return f

# M5Atom ヘッダー（オスピンヘッダーを裏面に。Atom の背面メスヘッダーへ挿す）
J1 = place("Connector_PinHeader_2.54mm", "PinHeader_1x05_P2.54mm_Vertical", "J1", "M5Atom 5P (3V3,G22,G19,G23,G33)",
           -7.62, -2.54, back=True, anchor_pad="1", padnets={"2": "/KEY", "4": "/LED_DATA"})
J2 = place("Connector_PinHeader_2.54mm", "PinHeader_1x04_P2.54mm_Vertical", "J2", "M5Atom 4P (GPIO,GPIO,5V,GND)",
           7.62, 0.0, back=True, anchor_pad="1", padnets={"3": "+5V", "4": "GND"})
# キースイッチ（中心を原点に。フットプリント原点はピン 1 = 中心から (2.54, -5.08)）
SW = place("Button_Switch_Keyboard", "SW_Cherry_MX_1.00u_PCB", "SW1", "Cherry MX", 2.54, -5.08,
           padnets={"1": "GND", "2": "/KEY"})
# LED: SK6812MINI-E を裏面に逆実装し、スイッチの LED 窓（ピンと反対側、中心から +5.08）の下の穴から光らせる
D1 = place("akey", "SK6812MINI-E_ReverseMount_HandSolder", "D1", "SK6812MINI-E", 0.0, 5.08, rot=180, back=True,
           padnets={"1": "/VLED", "3": "GND", "4": "/LED_DIN"})
# スルーホール部品は下端の帯（スイッチ下ハウジング 14 mm 角の外、y = 7〜11 mm）に立てて並べる
YP = 9.4
R1 = place("Resistor_THT", "R_Axial_DIN0204_L3.6mm_D1.6mm_P2.54mm_Vertical", "R1", "330", -6.6, YP,
           padnets={"1": "/LED_DATA", "2": "/LED_DIN"})
C1 = place("Capacitor_THT", "C_Disc_D3.0mm_W1.6mm_P2.50mm", "C1", "100n", 0.65, YP, rot=180, padnets={"1": "/VLED", "2": "GND"})
D2 = place("Diode_THT", "D_DO-35_SOD27_P2.54mm_Vertical_AnodeUp", "D2", "1N4148", 3.3, YP,
           padnets={"1": "/VLED", "2": "+5V"})

for f in (J1, J2, SW, D1, R1, C1, D2): f.Value().SetVisible(False)
J1.Reference().SetPosition(P(-7.62, -4.9)); J2.Reference().SetPosition(P(7.62, -2.2))
SW.Reference().SetPosition(P(-7.6, -9.2))
R1.Reference().SetPosition(P(-4.6, 7.95)); C1.Reference().SetPosition(P(-2.5, 7.95)); D2.Reference().SetPosition(P(5.2, 4.6))
D1.Reference().SetPosition(P(0.0, 2.9))
for f in (R1, C1, D2):
    f.Reference().SetTextSize(pcbnew.VECTOR2I(mm(0.8), mm(0.8))); f.Reference().SetTextThickness(mm(0.12))

def pad(f, n):
    p = [q for q in f.Pads() if q.GetNumber() == n][0].GetPosition()
    return (p.x / 1e6 - OX, p.y / 1e6 - OY)

W = 0.3
def track(net, layer, pts):
    for (x1, y1), (x2, y2) in zip(pts, pts[1:]):
        t = pcbnew.PCB_TRACK(b); t.SetStart(P(x1, y1)); t.SetEnd(P(x2, y2))
        t.SetWidth(mm(W)); t.SetLayer(layer); t.SetNet(nets[net]); b.Add(t)
F, B = pcbnew.F_Cu, pcbnew.B_Cu
def via(net, x, y):
    v = pcbnew.PCB_VIA(b); v.SetPosition(P(x, y)); v.SetWidth(mm(0.6)); v.SetDrill(mm(0.3))
    v.SetNet(nets[net]); b.Add(v)

# KEY: J1-2 → SW-2（表面）
track("/KEY", F, [pad(J1, "2"), pad(SW, "2")])
# LED_DATA: J1-4 → R1-1（表面。J1-5 を避ける）
track("/LED_DATA", F, [pad(J1, "4"), (-6.0, 6.6), pad(R1, "1")])
# LED_DIN: R1-2 → D1-4 DIN（裏面。D1 のパッドは裏面）
track("/LED_DIN", B, [pad(R1, "2"), pad(D1, "4")])
# +5V: J2-3 → D2 アノード（表面。J2-4 GND の内側を回る）
track("+5V", F, [pad(J2, "3"), (6.2, 6.5), pad(D2, "2")])
# VLED: D2 カソード → C1（表面）、ビアで裏面の D1-1 VDD へ（裏面 GND ベタを閉じ込めないように右から入る）
vdd = pad(D1, "1")
track("/VLED", F, [pad(D2, "1"), pad(C1, "1")])
track("/VLED", F, [pad(D2, "1"), (4.9, 7.2)])
via("/VLED", 4.9, 7.2)
track("/VLED", B, [(4.9, 7.2), (4.6, vdd[1]), vdd])
# GND: C1-2・D1-3・SW-1・J2-4 は裏面 GND ベタにつながる

# 外形 22 x 22 mm、角 R2（Atom 本体 24 x 24 mm よりひと回り小さく、中心は Atom 背面のネジ穴）
# 角は R2 mm で丸める（ケースに収めやすくするため。最も角に近いヘッダーのパッド (±7.62, 7.62) は角の円弧の範囲外）
H, RC = 11.0, 2.0
def edge(shape, **kw):
    s = pcbnew.PCB_SHAPE(b); s.SetShape(shape); s.SetLayer(pcbnew.Edge_Cuts); s.SetWidth(mm(0.05))
    if shape == pcbnew.SHAPE_T_SEGMENT:
        s.SetStart(P(*kw["a"])); s.SetEnd(P(*kw["b"]))
    else:
        s.SetCenter(P(*kw["c"])); s.SetStart(P(*kw["a"])); s.SetArcAngleAndEnd(pcbnew.EDA_ANGLE(90, pcbnew.DEGREES_T), True)
    b.Add(s)
k = H - RC
edge(pcbnew.SHAPE_T_SEGMENT, a=(-k, -H), b=(k, -H)); edge(pcbnew.SHAPE_T_SEGMENT, a=(H, -k), b=(H, k))
edge(pcbnew.SHAPE_T_SEGMENT, a=(k, H), b=(-k, H)); edge(pcbnew.SHAPE_T_SEGMENT, a=(-H, k), b=(-H, -k))
edge(pcbnew.SHAPE_T_ARC, c=(k, -k), a=(k, -H)); edge(pcbnew.SHAPE_T_ARC, c=(k, k), a=(H, k))
edge(pcbnew.SHAPE_T_ARC, c=(-k, k), a=(-k, H)); edge(pcbnew.SHAPE_T_ARC, c=(-k, -k), a=(-H, -k))

# 両面 GND ベタ
z = pcbnew.ZONE(b); z.SetLayer(B); z.SetNet(nets["GND"])
o = z.Outline(); o.NewOutline()
for x, y in [(-11, -11), (11, -11), (11, 11), (-11, 11)]: o.Append(mm(OX + x), mm(OY + y))
z.SetMinThickness(mm(0.25)); z.SetLocalClearance(mm(0.3)); b.Add(z)
zf = z.Duplicate(); zf.SetLayer(F); b.Add(zf)   # 表面にも GND ベタ

# シルク
def silk(s, x, y, layer=pcbnew.F_SilkS, size=0.8):
    t = pcbnew.PCB_TEXT(b); t.SetText(s); t.SetPosition(P(x, y)); t.SetLayer(layer)
    t.SetTextSize(pcbnew.VECTOR2I(mm(size), mm(size))); t.SetTextThickness(mm(0.12))
    if layer == pcbnew.B_SilkS: t.SetMirrored(True)
    b.Add(t)
silk("AKey Atom SW v0.3", 2.2, -9.2)

b.Save(OUT)
# 読み直してからゾーンを塗る（新規 BOARD のままだと Fill が落ちる）
b2 = pcbnew.LoadBoard(OUT)
pcbnew.ZONE_FILLER(b2).Fill(b2.Zones())
b2.Save(OUT)
for f in (J1, J2, SW, D1, R1, C1, D2):
    print(f.GetReference(), "B" if f.IsFlipped() else "F", [(p.GetNumber(), round(p.GetPosition().x/1e6-OX,3), round(p.GetPosition().y/1e6-OY,3), p.GetNetname()) for p in f.Pads()])
