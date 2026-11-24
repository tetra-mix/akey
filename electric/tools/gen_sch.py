"""akey_atom_switch.kicad_sch を生成する（KiCad 9 の標準ライブラリから記号を埋め込む）。"""
import uuid, os, re
KI = "/Applications/KiCad/KiCad.app/Contents/SharedSupport/symbols/"
OUT = os.path.join(os.path.dirname(__file__), "..", "akey_atom_switch.kicad_sch")
U = lambda: str(uuid.uuid4())
ROOT = "b7a1c2d3-0000-4000-8000-00000000a7e1"

PROJ_LIB = os.path.join(os.path.dirname(__file__), "..", "lib")
def libsym(lib, name):
    path = os.path.join(PROJ_LIB, lib + ".kicad_sym") if lib == "akey" else KI + lib + ".kicad_sym"
    t = open(path).read()
    i = t.find('(symbol "%s"' % name); d = 0
    for j in range(i, len(t)):
        if t[j] == '(': d += 1
        elif t[j] == ')':
            d -= 1
            if d == 0: break
    return t[i:j+1].replace('(symbol "%s"' % name, '(symbol "%s:%s"' % (lib, name), 1)

LIBS = [("Connector_Generic","Conn_01x05"),("Connector_Generic","Conn_01x04"),("Switch","SW_Push"),
        ("akey","SK6812MINI-E"),("Device","R"),("Device","C"),("Device","D"),("power","+5V"),("power","GND"),("power","PWR_FLAG")]
items = []
SYMUUID = {}
pwr_n = [0]

def prop(k, v, x, y, hide=False, ang=0):
    return '(property "%s" "%s" (at %.2f %.2f %d) (effects (font (size 1.27 1.27))%s))' % (k, v, x, y, ang, " (hide yes)" if hide else "")

def sym(lib_id, ref, value, x, y, rot=0, fp="", pins=(), power=False, desc="", refat=None, valat=None):
    u = U(); SYMUUID[ref] = u
    hide = power
    s = '(symbol (lib_id "%s") (at %.2f %.2f %d) (unit 1) (exclude_from_sim no) (in_bom %s) (on_board %s) (dnp no) (uuid "%s")\n' % (
        lib_id, x, y, rot, "no" if power else "yes", "no" if power else "yes", u)
    rx, ry = refat if refat else (x, y - 5.08 if not power else y + 3.81)
    vx, vy = valat if valat else (x, y + 5.08 if not power else y - 3.81 if lib_id != "power:GND" else y + 3.81)
    s += prop("Reference", ref, rx, ry, hide) + "\n"
    s += prop("Value", value, vx, vy) + "\n"
    s += prop("Footprint", fp, x, y, True) + "\n" + prop("Datasheet", "~", x, y, True) + "\n" + prop("Description", desc, x, y, True) + "\n"
    for p in pins: s += '(pin "%s" (uuid "%s"))\n' % (p, U())
    s += '(instances (project "akey_atom_switch" (path "/%s" (reference "%s") (unit 1))))\n)' % (ROOT, ref)
    items.append(s)

def power(kind, x, y, rot=0):
    pwr_n[0] += 1
    ref = ("#FLG%02d" if kind == "PWR_FLAG" else "#PWR%02d") % pwr_n[0]
    sym("power:" + kind, ref, kind, x, y, rot, pins=("1",), power=True)

def wire(x1, y1, x2, y2):
    items.append('(wire (pts (xy %.2f %.2f) (xy %.2f %.2f)) (stroke (width 0) (type default)) (uuid "%s"))' % (x1, y1, x2, y2, U()))

def label(name, x, y, ang=0):
    just = "left bottom" if ang == 0 else "right bottom"
    items.append('(label "%s" (at %.2f %.2f %d) (fields_autoplaced yes) (effects (font (size 1.27 1.27)) (justify %s)) (uuid "%s"))' % (name, x, y, ang, just, U()))

def nc(x, y):
    items.append('(no_connect (at %.2f %.2f) (uuid "%s"))' % (x, y, U()))

def text(s, x, y, size=1.27):
    items.append('(text "%s" (exclude_from_sim no) (at %.2f %.2f 0) (effects (font (size %.2f %.2f)) (justify left bottom)) (uuid "%s"))' % (s, x, y, size, size, U()))

# ---- J1: M5Atom 5 ピン列（3V3 / G22 / G19 / G23 / G33。AtomS3 では 3V3 / G5 / G6 / G7 / G8）
J1x, J1y = 63.5, 76.2
sym("Connector_Generic:Conn_01x05", "J1", "M5Atom 5P (3V3,G22,G19,G23,G33)", J1x, J1y,
    fp="Connector_PinHeader_2.54mm:PinHeader_1x05_P2.54mm_Vertical", pins="12345", refat=(J1x, J1y - 10.16), valat=(J1x, J1y + 10.16), desc="M5Atom 背面ヘッダー 5 ピン列へ挿すオスピンヘッダー")
px = J1x - 5.08
nc(px, 71.12)
wire(px, 73.66, px - 5.08, 73.66); label("KEY", px - 5.08, 73.66, 180)
nc(px, 76.20)
wire(px, 78.74, px - 5.08, 78.74); label("LED_DATA", px - 5.08, 78.74, 180)
nc(px, 81.28)
text("J1: 1=3V3(未使用) 2=G22(AtomS3:G5) 3=G19(G6) 4=G23(G7) 5=G33(G8)", 30.48, 60.96)

# ---- J2: M5Atom 4 ピン列（GPIO / GPIO / 5V / GND）
J2x, J2y = 63.5, 101.6
sym("Connector_Generic:Conn_01x04", "J2", "M5Atom 4P (GPIO,GPIO,5V,GND)", J2x, J2y,
    fp="Connector_PinHeader_2.54mm:PinHeader_1x04_P2.54mm_Vertical", pins="1234", refat=(J2x, J2y - 7.62), valat=(J2x, J2y + 12.7), desc="M5Atom 背面ヘッダー 4 ピン列へ挿すオスピンヘッダー")
px = J2x - 5.08
nc(px, 99.06); nc(px, 101.60)
wire(px, 104.14, px - 7.62, 104.14); wire(px - 7.62, 104.14, px - 7.62, 101.6); power("+5V", px - 7.62, 101.6)
wire(px, 106.68, px - 5.08, 106.68); power("GND", px - 5.08, 106.68)
text("J2: 1,2=GPIO(未使用) 3=5V 4=GND", 30.48, 91.44)

# ---- SW1: キースイッチ（G22/G5 と GND。ファームは INPUT_PULLUP なので外付け抵抗なし）
sym("Switch:SW_Push", "SW1", "Cherry MX", 101.6, 73.66,
    fp="Button_Switch_Keyboard:SW_Cherry_MX_1.00u_PCB", pins="12", desc="MX 互換キースイッチ（PCB マウント 5 ピン / プレート 3 ピン）")
wire(96.52, 73.66, 91.44, 73.66); wire(91.44, 73.66, 91.44, 76.2); power("GND", 91.44, 76.2)
wire(106.68, 73.66, 111.76, 73.66); label("KEY", 111.76, 73.66, 0)
text("キーは内部プルアップ（INPUT_PULLUP）、押すと LOW", 88.9, 63.5)

# ---- D2: 5V から 1 本ダイオードを通して LED の電源に（VDD を約 4.1〜4.4V に下げる）
sym("Device:D", "D2", "1N4148", 152.4, 101.6, fp="Diode_THT:D_DO-35_SOD27_P2.54mm_Vertical_AnodeUp", pins="12",
    refat=(152.4, 97.79), valat=(152.4, 105.41), desc="VLED = 5V - Vf。VIH = 0.7 x VLED を 3.3V 信号より下げる")
wire(156.21, 101.6, 162.56, 101.6); power("+5V", 162.56, 101.6)
wire(148.59, 101.6, 142.24, 101.6); label("VLED", 142.24, 101.6, 180)

# ---- R1: データ線の直列抵抗
sym("Device:R", "R1", "330", 101.6, 101.6, fp="Resistor_THT:R_Axial_DIN0204_L3.6mm_D1.6mm_P2.54mm_Vertical", pins="12", refat=(104.14, 100.33), valat=(104.14, 102.87))
wire(101.6, 97.79, 101.6, 93.98); label("LED_DATA", 101.6, 93.98, 0)
wire(101.6, 105.41, 101.6, 109.22); label("LED_DIN", 101.6, 109.22, 0)

# ---- D1: SK6812MINI-E（逆実装。OPSCO Rev.04: 1 VDD, 2 DOUT, 3 GND, 4 DIN）
sym("akey:SK6812MINI-E", "D1", "SK6812MINI-E", 127.0, 101.6, fp="akey:SK6812MINI-E_ReverseMount_HandSolder", pins="1234", refat=(132.08, 92.71), valat=(132.08, 111.76))
wire(119.38, 101.6, 114.3, 101.6); label("LED_DIN", 114.3, 101.6, 180)
wire(127.0, 93.98, 127.0, 88.9); label("VLED", 127.0, 88.9, 0)
wire(127.0, 109.22, 127.0, 114.3); power("GND", 127.0, 114.3)
nc(134.62, 101.6)

# ---- C1: LED のパスコン
sym("Device:C", "C1", "100n", 144.78, 116.84, fp="Capacitor_THT:C_Disc_D3.0mm_W1.6mm_P2.50mm", pins="12", refat=(148.59, 115.57), valat=(148.59, 118.11))
wire(144.78, 113.03, 144.78, 110.49); label("VLED", 144.78, 110.49, 0)
wire(144.78, 120.65, 144.78, 123.19); power("GND", 144.78, 123.19)
text("SK6812MINI-E の VDD は 3.7〜5.5V、VIH は 0.7 x VDD（データシート Rev.04）", 109.22, 78.74)
text("→ 5V からダイオード 1 本で VLED 約 4.1〜4.4V、VIH 約 2.9〜3.1V で 3.3V 信号を受ける", 109.22, 81.28)

# ---- PWR_FLAG（電源はヘッダー経由で Atom から来る）
wire(177.8, 88.9, 177.8, 93.98); power("+5V", 177.8, 88.9); power("PWR_FLAG", 177.8, 93.98, 180)
wire(187.96, 93.98, 187.96, 99.06); power("PWR_FLAG", 187.96, 93.98); power("GND", 187.96, 99.06)
wire(198.12, 93.98, 198.12, 99.06); power("PWR_FLAG", 198.12, 93.98); label("VLED", 198.12, 99.06, 0)

out = ['(kicad_sch (version 20250114) (generator "eeschema") (generator_version "9.0")',
       '(uuid "%s")' % ROOT, '(paper "A4")',
       '(title_block (title "AKey M5Atom key switch board") (rev "0.1") (comment 1 "Header geometry: M5Stack M5_Hardware Common/Atomic_Type_A"))',
       '(lib_symbols'] + [libsym(l, n) for l, n in LIBS] + [')'] + items + [
       '(sheet_instances (path "/" (page "1")))', '(embedded_fonts no)', ')']
open(OUT, "w").write("\n".join(out) + "\n")
import json; json.dump(SYMUUID, open(os.path.join(os.path.dirname(__file__), "sym_uuids.json"), "w"), indent=1)
print("wrote", OUT)
