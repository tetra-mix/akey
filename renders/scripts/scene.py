"""Build the akey product scene and render shots.

usage: python scene.py <shot> <out.png> [samples] [res_x] [res_y]
shots: hero, exploded, led, top
Units: 1 BU = 1 mm. Coordinates follow case/check_fit.py: board centre at origin,
z = 0 is the PCB bottom, +y is the side away from USB-C.
"""
import sys, math
import bpy, bmesh, numpy as np
from mathutils import Vector, Matrix, Euler

shot = sys.argv[1]
out = sys.argv[2]
samples = int(sys.argv[3]) if len(sys.argv) > 3 else 64
rx = int(sys.argv[4]) if len(sys.argv) > 4 else 1600
ry = int(sys.argv[5]) if len(sys.argv) > 5 else 1200

W = '/home/user/work/'
ATOM_GAP = 2.5          # PCB bottom to Atom back
PCB_T = 1.6
SW_Z = PCB_T            # switch model z=0 sits on PCB top
CAP_Z = SW_Z + 11.6     # keycap skirt bottom

EXP = shot == 'exploded'
OFF = dict(atom=-22, board=0, case=16, switch=34, cap=58) if EXP else dict(atom=0, board=0, case=0, switch=0, cap=0)

bpy.ops.wm.read_factory_settings(use_empty=True)
scn = bpy.context.scene
scn.unit_settings.scale_length = 0.001
scn.unit_settings.length_unit = 'MILLIMETERS'


# ---------------------------------------------------------------- materials
def mat(name, base=(0.5, 0.5, 0.5), rough=0.5, metal=0.0, trans=0.0, ior=1.45,
        sss=0.0, emit=None, emit_s=0.0, coat=0.0, alpha=1.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes['Principled BSDF']
    b.inputs['Base Color'].default_value = (*base, 1)
    b.inputs['Roughness'].default_value = rough
    b.inputs['Metallic'].default_value = metal
    b.inputs['Transmission Weight'].default_value = trans
    b.inputs['IOR'].default_value = ior
    b.inputs['Coat Weight'].default_value = coat
    if sss:
        b.inputs['Subsurface Weight'].default_value = sss
        b.inputs['Subsurface Radius'].default_value = (1.0, 0.9, 0.8)
        b.inputs['Subsurface Scale'].default_value = 1.2
    if emit:
        b.inputs['Emission Color'].default_value = (*emit, 1)
        b.inputs['Emission Strength'].default_value = emit_s
    b.inputs['Alpha'].default_value = alpha
    return m


def srgb(h):
    h = h.lstrip('#')
    c = [int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    return tuple(x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4 for x in c)


M_ATOM = mat('atom', srgb('#4a4c52'), rough=0.38, coat=0.2)
M_CASE = mat('case_pla', srgb('#e9e6df'), rough=0.62, sss=0.4)
M_SW_BOT = mat('sw_bottom', srgb('#1a1a1c'), rough=0.35)
M_SW_TOP = mat('sw_top_clear', (0.95, 0.97, 1.0), rough=0.06, trans=1.0, ior=1.49)

def shadow_clear(m, amount=0.85):
    nt = m.node_tree; b = nt.nodes['Principled BSDF']; o = nt.nodes['Material Output']
    lp = nt.nodes.new('ShaderNodeLightPath'); tr = nt.nodes.new('ShaderNodeBsdfTransparent')
    mx = nt.nodes.new('ShaderNodeMixShader'); mul = nt.nodes.new('ShaderNodeMath'); mul.operation = 'MULTIPLY'
    mul.inputs[1].default_value = amount
    nt.links.new(lp.outputs['Is Shadow Ray'], mul.inputs[0])
    nt.links.new(mul.outputs[0], mx.inputs['Fac'])
    nt.links.new(b.outputs[0], mx.inputs[1]); nt.links.new(tr.outputs[0], mx.inputs[2])
    nt.links.new(mx.outputs[0], o.inputs['Surface'])


shadow_clear(M_SW_TOP)
M_STEM = mat('sw_stem', srgb('#8a4a1f'), rough=0.3)
M_SPRING = mat('spring', (0.85, 0.85, 0.86), rough=0.2, metal=1.0)
M_GOLD = mat('gold', srgb('#d8b56a'), rough=0.25, metal=1.0)
M_CAP = mat('keycap_pbt', srgb('#f1eee8'), rough=0.55, sss=0.6 if shot == 'led' else 0.35)
M_LED_BODY = mat('led_body', (0.9, 0.9, 0.9), rough=0.2)
LED_COL = (1.0, 0.12, 0.55) if shot == 'led' else (0.25, 0.65, 1.0)
M_LED = mat('led_emit', (1, 1, 1), rough=0.3, emit=LED_COL, emit_s=60 if shot == 'led' else 25)

# case layer lines: fine wave bump along Z
nt = M_CASE.node_tree
tc = nt.nodes.new('ShaderNodeTexCoord')
wave = nt.nodes.new('ShaderNodeTexWave')
wave.wave_type = 'BANDS'; wave.bands_direction = 'Z'
wave.inputs['Scale'].default_value = 1 / 0.2 * 0.5   # 0.2 mm layers (object coords in mm)
wave.inputs['Distortion'].default_value = 0.0
bump = nt.nodes.new('ShaderNodeBump'); bump.inputs['Strength'].default_value = 0.08
nt.links.new(tc.outputs['Object'], wave.inputs['Vector'])
nt.links.new(wave.outputs['Fac'], bump.inputs['Height'])
nt.links.new(bump.outputs['Normal'], nt.nodes['Principled BSDF'].inputs['Normal'])


def assign(o, m):
    o.data.materials.clear(); o.data.materials.append(m)


def smooth(o, angle=35):
    for p in o.data.polygons: p.use_smooth = True
    mod = o.modifiers.new('ws', 'WEIGHTED_NORMAL') if False else None
    try:
        bpy.context.view_layer.objects.active = o
        bpy.ops.object.shade_smooth_by_angle(angle=math.radians(angle))
    except Exception:
        o.data.set_sharp_from_angle(angle=math.radians(angle))


def import_stl(path):
    bpy.ops.object.select_all(action='DESELECT')
    bpy.ops.wm.stl_import(filepath=path)
    return bpy.context.selected_objects[0]


def mesh_from(name, V, F):
    me = bpy.data.meshes.new(name)
    me.from_pydata(V.tolist(), [], F.tolist())
    me.validate(); me.update()
    o = bpy.data.objects.new(name, me)
    scn.collection.objects.link(o)
    return o


# ---------------------------------------------------------------- Atom
atom = import_stl('/home/user/dl/Atom-Lite.stl')
bpy.context.view_layer.objects.active = atom
bpy.ops.object.mode_set(mode='EDIT'); bpy.ops.mesh.separate(type='LOOSE'); bpy.ops.object.mode_set(mode='OBJECT')
for o in list(bpy.context.selected_objects):
    xs = [v.co.x for v in o.data.vertices]
    if abs(min(xs) + 12) > 0.1:
        bpy.data.objects.remove(o)
        continue
    atom = o
atom.name = 'M5Atom'
assign(atom, M_ATOM); smooth(atom)
atom.rotation_euler = (0, math.pi, 0)
atom.location = (0, 0, -30 - ATOM_GAP + OFF['atom'])
bev = atom.modifiers.new('bevel', 'BEVEL'); bev.width = 0.25; bev.segments = 2; bev.limit_method = 'ANGLE'

# dark interior so the Atom's openings don't show through to the floor
bpy.ops.mesh.primitive_cube_add(size=1, location=(0, 0, -7.25 - (ATOM_GAP - 2.5) + OFF['atom']))
fill = bpy.context.object; fill.name = 'atom_inner'; fill.scale = (22.6, 22.6, 8.6)
assign(fill, mat('atom_inner', (0.01, 0.01, 0.012), rough=0.8))

# ---------------------------------------------------------------- board (KiCad GLB, metres, KiCad page coords)
bpy.ops.object.select_all(action='DESELECT')
bpy.ops.import_scene.gltf(filepath=W + 'board.glb')
board_root = bpy.data.objects.new('board_root', None)
scn.collection.objects.link(board_root)
for o in list(bpy.context.selected_objects):
    if o.parent is None:
        o.parent = board_root
board_root.scale = (1, 1, 1)  # importer already converts m -> mm
board_root.location = (-100, 100, OFF['board'])
for o in board_root.children_recursive:
    if o.type == 'MESH':
        for s in o.material_slots:
            if s.material:
                b = s.material.node_tree.nodes.get('Principled BSDF')
                if b and 'Roughness' in b.inputs and s.material.name.startswith('mat_'):
                    pass

# ---------------------------------------------------------------- LED (SK6812MINI-E, reverse mount in the board hole)
led_y = -5.08
bpy.ops.mesh.primitive_cube_add(size=1, location=(0, led_y, 0.75 + OFF['board']))
led = bpy.context.object; led.name = 'SK6812'; led.scale = (3.2, 2.8, 1.4); assign(led, M_LED_BODY)
bpy.ops.mesh.primitive_cylinder_add(radius=0.9, depth=0.25, location=(0, led_y, 1.5 + OFF['board']))
lens = bpy.context.object; lens.name = 'LED_lens'; assign(lens, M_LED)
if shot in ('led', 'hero', 'top'):
    bpy.ops.object.light_add(type='POINT', location=(0, led_y + 0.6, PCB_T + 6.2 + OFF['board']))
    pl = bpy.context.object; pl.data.color = LED_COL
    pl.data.energy = (1.2 if shot == 'led' else 0.25) * float(__import__('os').environ.get('LEDMUL', '200'))
    pl.data.shadow_soft_size = 0.8

# ---------------------------------------------------------------- case
case = import_stl('/home/user/akey/case/akey_case.stl')
case.name = 'case'; assign(case, M_CASE); smooth(case, 30)
case.location.z = OFF['case']

# ---------------------------------------------------------------- switch (KiSwitch VRML, z=0 = PCB top)
d = np.load(W + 'switch.npz')
sw_root = bpy.data.objects.new('switch', None); scn.collection.objects.link(sw_root)
for g in sorted({k.split('__')[0] for k in d.files}):
    V, F, C = d[g + '__v'], d[g + '__f'], d[g + '__c']
    o = mesh_from('sw_' + g, V, F); o.parent = sw_root
    smooth(o, 40)
    c = tuple(round(float(x), 3) for x in C)
    if c == (0.533, 0.235, 0.0):
        assign(o, M_STEM)
    elif c == (1.0, 1.0, 1.0):
        assign(o, M_SW_TOP)
    elif c == (0.859, 0.738, 0.496):
        assign(o, M_GOLD)
    elif c == (0.824, 0.82, 0.781):
        assign(o, M_SPRING)
    else:
        assign(o, M_SW_BOT)
sw_root.rotation_euler.z = math.radians(float(__import__('os').environ.get('SW_ROT', '0')))
sw_root.location = (0, 0, SW_Z + OFF['switch'])

# ---------------------------------------------------------------- keycap (KeyV2 OEM R3)
cap = import_stl(W + 'keycap.stl')
cap.name = 'keycap'; assign(cap, M_CAP); smooth(cap, 30)
cap.location = (0, 0, CAP_Z + OFF['cap'])

# ---------------------------------------------------------------- environment
world = bpy.data.worlds.new('w'); scn.world = world; world.use_nodes = True
bg = world.node_tree.nodes['Background']
bg.inputs['Color'].default_value = (0.01, 0.011, 0.013, 1) if shot != 'led' else (0.002, 0.002, 0.003, 1)
bg.inputs['Strength'].default_value = 1.0

# floor with a soft back curve
FLOOR_Z = -12.0 - ATOM_GAP + 2.5 + (OFF['atom'] if EXP else 0) - (6 if EXP else 0)
bpy.ops.mesh.primitive_plane_add(size=20000, location=(0, 0, FLOOR_Z))
floor = bpy.context.object; floor.name = 'floor'
fm = mat('floor', srgb('#1b1c20') if shot != 'led' else srgb('#0d0d10'), rough=0.55, coat=0.0)
assign(floor, fm)


def area(name, loc, target, size, energy, color=(1, 1, 1), shape='RECTANGLE', sy=None):
    bpy.ops.object.light_add(type='AREA', location=loc)
    l = bpy.context.object; l.name = name
    l.data.shape = shape; l.data.size = size; l.data.size_y = sy or size
    l.data.energy = energy * LMUL; l.data.color = color
    l.visible_camera = False
    d = Vector(target) - Vector(loc)
    l.rotation_euler = d.to_track_quat('-Z', 'Y').to_euler()
    return l


LMUL = float(__import__('os').environ.get('LMUL', '1'))
T = Vector((0, 0, 4 + (OFF['case'] if EXP else 0)))
if shot == 'led':
    area('key', (-120, -140, 160), T, 160, 0.8e3, (0.8, 0.85, 1.0))
    area('rim_c', (140, 120, 60), T, 30, 2.5e3, (0.3, 0.6, 1.0), sy=120)
    area('rim_m', (-150, 110, 40), T, 30, 1.8e3, (1.0, 0.25, 0.6), sy=120)
else:
    area('key', (-110, -150, 170), T, 140, 9e3, (1.0, 0.97, 0.92))
    area('fill', (170, -60, 60), T, 120, 2.2e3, (0.85, 0.9, 1.0))
    area('rim', (40, 180, 90), T, 40, 9e3, (0.75, 0.85, 1.0), sy=160)
    area('top', (0, 0, 260), T, 200, 2e3)

# ---------------------------------------------------------------- camera
cam_d = bpy.data.cameras.new('cam'); cam = bpy.data.objects.new('cam', cam_d); scn.collection.objects.link(cam)
scn.camera = cam
views = {
    'hero':     ((-120, -165, 95), (0, 0, 0.0), 85),
    'led':      ((-95, -135, 30), (0, 0, 5.0), 85),
    'exploded': ((-230, -320, 150), (0, 0, 16), 105),
    'top':      ((125, 150, 40), (0, 0, 1.5), 95),
}
loc, tgt, lens_mm = views[shot]
cam.location = loc
cam.rotation_euler = (Vector(tgt) - Vector(loc)).to_track_quat('-Z', 'Y').to_euler()
cam_d.lens = lens_mm
cam_d.sensor_width = 36
cam_d.clip_start = 1; cam_d.clip_end = 5000
cam_d.dof.use_dof = True
foc = bpy.data.objects.new('focus', None); scn.collection.objects.link(foc); foc.location = tgt
cam_d.dof.focus_object = foc
cam_d.dof.aperture_fstop = {'hero': 5.6, 'led': 4.0, 'exploded': 11, 'top': 4.0}[shot]

# ---------------------------------------------------------------- render settings
scn.render.engine = 'CYCLES'
scn.cycles.device = 'CPU'
scn.cycles.samples = samples
scn.cycles.use_denoising = True
scn.cycles.max_bounces = 12
scn.cycles.transmission_bounces = 12
scn.cycles.caustics_reflective = False
scn.render.resolution_x = rx; scn.render.resolution_y = ry
scn.render.resolution_percentage = 100
scn.view_settings.view_transform = 'AgX'
scn.view_settings.look = 'AgX - Medium High Contrast'
scn.render.film_transparent = False
scn.render.image_settings.file_format = 'PNG'
scn.render.filepath = out
if '--blend' in sys.argv:
    bpy.ops.wm.save_as_mainfile(filepath=out.replace('.png', '.blend'))
bpy.ops.render.render(write_still=True)
print('WROTE', out)
