#!/usr/bin/env python3
"""Converts a skinned character GLB into the compact files the app loads:
   assets/avatar/model.json  skeleton, materials, mesh table
   assets/avatar/model.bin   vertex / index data (little endian)
   assets/avatar/*.webp      diffuse textures downsized to <= 1024 px
Usage: python3 tool/convert_avatar_glb.py path/to/Aariz_2.glb [out_dir]
Needs: numpy, Pillow (with WebP).  Only base-colour textures are used by the app's renderer."""
import io, json, sys, os
import numpy as np
from PIL import Image
sys.path.insert(0, os.path.dirname(__file__))
from glb_reader import load, accessor, local_mat, world_mats

src = sys.argv[1]
out = sys.argv[2] if len(sys.argv) > 2 else os.path.join(os.path.dirname(__file__), '..', 'assets', 'avatar')
os.makedirs(out, exist_ok=True)
j, binb = load(src)
nodes = j['nodes']; skin = j['skins'][0]; jn = skin['joints']
W, parent = world_mats(j)
ibm_all = accessor(j, binb, skin['inverseBindMatrices']).reshape(-1, 16)  # column-major as stored

# --- which skin joints carry weight
prims = j['meshes'][0]['primitives']
used = set()
for p in prims:
    J = accessor(j, binb, p['attributes']['JOINTS_0']); Wt = accessor(j, binb, p['attributes']['WEIGHTS_0'])
    used |= set(int(x) for x in np.unique(J[Wt > 1e-4]))
used_nodes = {jn[k] for k in used}
# keep ancestors so the hierarchy is complete up to the root
keep = set(used_nodes)
for n in list(used_nodes):
    c = n
    while c in parent:
        c = parent[c]; keep.add(c)
# depth-first order from the scene root(s)
order = []
def visit(n):
    if n not in keep: return
    order.append(n)
    for c in nodes[n].get('children', []): visit(c)
for r in j['scenes'][0]['nodes']: visit(r)
index = {n: i for i, n in enumerate(order)}
skin_index = {jn[k]: k for k in range(len(jn))}

joints = []
for n in order:
    nd = nodes[n]
    if 'matrix' in nd:
        raise SystemExit('matrix-based nodes are not supported')
    e = {'name': nd['name'], 'parent': index[parent[n]] if n in parent else -1,
         't': nd.get('translation', [0, 0, 0]), 'r': nd.get('rotation', [0, 0, 0, 1]), 's': nd.get('scale', [1, 1, 1])}
    if n in skin_index:
        e['ibm'] = [float(x) for x in ibm_all[skin_index[n]]]
    joints.append(e)

# --- textures
def image_bytes(i):
    v = j['bufferViews'][j['images'][i]['bufferView']]
    return binb[v.get('byteOffset', 0):v.get('byteOffset', 0) + v['byteLength']]
tex_files = {}
def tex_for(material):
    pb = material.get('pbrMetallicRoughness', {})
    t = pb.get('baseColorTexture')
    if not t: return None
    src_i = j['textures'][t['index']]['source']
    if src_i in tex_files: return tex_files[src_i]
    im = Image.open(io.BytesIO(image_bytes(src_i))).convert('RGBA')
    im.thumbnail((1024, 1024), Image.LANCZOS)
    name = f'tex{src_i}.webp'
    im.save(os.path.join(out, name), 'WEBP', quality=88, alpha_quality=90, method=6)
    tex_files[src_i] = name
    return name

SKIP = ('Std_Tearline_R', 'Std_Tearline_L')           # tiny transparent decals: not drawn
MASK = ('Std_Eyelash', 'mat_hair_short_straight_Transparency')  # alpha-tested cards
OVERRIDE = {  # untextured materials: sensible colours (sRGB hex) instead of the exporter's grey
    'Std_Nails': ('#E7B8A3', 0.35), 'Std_Eye_R': ('#F4EFEA', 0.3), 'Std_Eye_L': ('#F4EFEA', 0.3),
    'UpperTeeth': ('#F2EBDD', 0.4), 'LowerTeeth': ('#F2EBDD', 0.4), 'Std_Tongue': ('#C46F70', 0.5),
    'Toon_Pants_A': ('#262626', 0.85),
}
ROUGH = {'Std_Skin_Head': 0.55, 'Std_Skin_Arm': 0.55, 'Std_Cornea_R': 0.25, 'Std_Cornea_L': 0.25, 'Std_Eyelash': 0.7,
         'mat_hair_short_straight_Transparency': 0.75, 'Toon_Hoodie': 0.8, 'GoZMesh_Default_Material': 0.7}

# --- binary buffers
chunks = []; cursor = 0
def push(arr):
    global cursor
    b = np.ascontiguousarray(arr).tobytes()
    pad = (-len(b)) % 4
    chunks.append(b + b'\0' * pad)
    off = cursor; cursor += len(b) + pad
    return off, len(b)

remap = np.zeros(len(jn), dtype=np.int32)
for k in range(len(jn)):
    remap[k] = index.get(jn[k], 0)

mesh_table = []
for pi, p in enumerate(prims):
    mat = j['materials'][p['material']]; name = mat['name']
    if name in SKIP: continue
    P = accessor(j, binb, p['attributes']['POSITION']).astype(np.float32)
    N = accessor(j, binb, p['attributes']['NORMAL']).astype(np.float32)
    UV = accessor(j, binb, p['attributes']['TEXCOORD_0']).astype(np.float32)
    J = remap[accessor(j, binb, p['attributes']['JOINTS_0']).astype(np.int64)].astype(np.uint16)
    Wt = accessor(j, binb, p['attributes']['WEIGHTS_0']).astype(np.float32)
    Wt = Wt / np.maximum(Wt.sum(1, keepdims=True), 1e-6)
    I = accessor(j, binb, p['indices']).astype(np.uint16).reshape(-1)
    e = {'name': name, 'vertices': int(len(P)), 'indices': int(len(I))}
    for key, arr in (('pos', P), ('nrm', N), ('uv', UV), ('joints', J), ('weights', Wt), ('idx', I)):
        e[key] = push(arr)[0]
    tex = tex_for(mat)
    e['texture'] = tex
    if tex is None:
        hexc, rough = OVERRIDE.get(name, ('#CCCCCC', 0.6))
        e['color'] = hexc; e['roughness'] = rough
    else:
        e['color'] = '#FFFFFF'; e['roughness'] = ROUGH.get(name, 0.6)
    e['alphaMask'] = name in MASK
    mesh_table.append(e)

open(os.path.join(out, 'model.bin'), 'wb').write(b''.join(chunks))
json.dump({'source': os.path.basename(src), 'joints': joints, 'meshes': mesh_table}, open(os.path.join(out, 'model.json'), 'w'), separators=(',', ':'))
print('joints', len(joints), 'meshes', len(mesh_table), 'bin KB', cursor // 1024, 'textures', sorted(tex_files.values()))

# ---------------------------------------------------------------------------------------------
# Rig profile: the body proportions and body/face landmarks the IK solver needs, measured from the
# model's rest pose (so signs that touch the forehead, chin, chest... land on THIS character).
# Landmarks follow the app's side-relative convention [x (towards that hand's side), y up, z forward].
def rest_vertices(prim_names):
    skm = np.array([W[jn[k]] @ ibm_all[k].reshape(4, 4).T for k in range(len(jn))])
    outs = []
    for p in prims:
        if j['materials'][p['material']]['name'] not in prim_names: continue
        P = accessor(j, binb, p['attributes']['POSITION']); Jt = accessor(j, binb, p['attributes']['JOINTS_0']); Wt = accessor(j, binb, p['attributes']['WEIGHTS_0'])
        Ph = np.hstack([P, np.ones((len(P), 1))]); o = np.zeros((len(P), 3))
        for c in range(4): o += Wt[:, c:c + 1] * np.einsum('nij,nj->ni', skm[Jt[:, c]], Ph)[:, :3]
        outs.append(o)
    return np.vstack(outs)

name2node = {nodes[i]['name']: i for i in order}
def bone(n): return W[name2node[n]][:3, 3].astype(float)
head_v = rest_vertices(('Std_Skin_Head',))
cloth_v = rest_vertices(('Toon_Hoodie',))
hair_v = rest_vertices(('mat_hair_short_straight_Transparency',))
face_mask = head_v[:, 1] > bone('neck_01')[1] + 0.02

def front_z(vs, x, y, r=0.012, ry=None):
    m = (np.abs(vs[:, 0] - x) < r) & (np.abs(vs[:, 1] - y) < (ry or r))
    return float(vs[m, 2].max()) if m.any() else float(vs[:, 2].max())

H = head_v[face_mask]
eyeL, eyeR = bone('DEF-eye_L'), bone('DEF-eye_R')
eye_y = float((eyeL[1] + eyeR[1]) / 2); eye_x = float(abs(eyeL[0] - eyeR[0]) / 2)
lips = np.array([bone(n) for n in name2node if n.startswith('DEF-lip_')])
mouth_y = float(lips[:, 1].mean())
nose_m = (np.abs(H[:, 0]) < 0.012) & (H[:, 1] < eye_y) & (H[:, 1] > mouth_y)
nose_i = np.argmax(np.where(nose_m, H[:, 2], -9)); nose_y = float(H[nose_i, 1]); nose_z = float(H[nose_i, 2])
chin_m = np.abs(H[:, 0]) < 0.012
chin_bottom = float(H[chin_m, 1].min())
top_y = float(hair_v[:, 1].max())
ear_m = np.abs(H[:, 1] - (eye_y - 0.02)) < 0.015
ear_x = float(np.abs(H[ear_m, 0]).max())
center_z = float(H[ear_m, 2].mean())

AH = lambda dy: 1.607 + dy  # AARIZ head-centre-relative heights
anchors_a = [AH(-0.098), AH(-0.06), AH(-0.02), AH(0.008), AH(0.135)]
anchors_g = [chin_bottom + 0.015, mouth_y, nose_y, eye_y, top_y]
def fy(y): return float(np.interp(y, anchors_a, anchors_g, left=None, right=None)) if anchors_a[0] <= y <= anchors_a[-1] else float(anchors_g[0] + (y - anchors_a[0]) * (anchors_g[1] - anchors_g[0]) / (anchors_a[1] - anchors_a[0]) if y < anchors_a[0] else anchors_g[-1] + (y - anchors_a[-1]) * (anchors_g[-1] - anchors_g[-2]) / (anchors_a[-1] - anchors_a[-2]))
kx = ear_x / 0.108

def face_pt(ax, ay, standoff=0.003, z=None):
    x = kx * ax; y = fy(ay)
    return [x, y, (front_z(H, x, y) + standoff) if z is None else z]

neck_y = float(bone('neck_01')[1]); pelvis_y = float(bone('pelvis')[1])
clav = bone('clavicle_l'); sh = bone('upperarm_l'); el = bone('lowerarm_l'); wr = bone('hand_l')
shoulder_line = float((sh[1] + clav[1]) / 2)
kt = (shoulder_line - pelvis_y) / (1.425 - 0.98)          # torso scale vs the original rig
def by(ay): return pelvis_y + (ay - 0.98) * kt               # AARIZ torso height -> this model
def body_pt(ax, ay, standoff=0.004):
    y = by(ay); x = kx * 0 + ax
    return [x, y, front_z(cloth_v, x, y, 0.06, 0.03) + standoff]
chest_front = front_z(cloth_v, 0.0, by(1.34), 0.06, 0.03)
dz = chest_front - 0.125; dy = shoulder_line - 1.425

loc = {
    'top': [0.0, top_y, center_z + 0.02], 'forehead': face_pt(0, AH(0.07)), 'temple': [kx * 0.095, fy(AH(0.045)), center_z + 0.06],
    'eye': face_pt(0.036, AH(0.008), 0.006), 'nose': [0.0, nose_y, nose_z + 0.003], 'cheek': face_pt(0.068, AH(-0.03)),
    'ear': [ear_x, fy(AH(-0.004)), center_z], 'mouth': face_pt(0, AH(-0.06)), 'chin': face_pt(0, AH(-0.098)), 'jaw': face_pt(0.06, AH(-0.07)),
    'neck': [0.0, neck_y - 0.01, front_z(H, 0.0, neck_y - 0.01, 0.015) + 0.005],
    'shoulder': [float(sh[0]) * 0.95, float(sh[1]) + 0.02, float(sh[2]) + 0.1],
    'chest': body_pt(0.0, 1.34), 'chestSide': body_pt(0.085, 1.33), 'heart': body_pt(-0.06, 1.32), 'stomach': body_pt(0.0, 1.12),
    'waist': body_pt(0.13, 1.04),
    'neutral': [0.08, by(1.23), 0.33 + dz], 'neutralHigh': [0.08, by(1.39), 0.33 + dz], 'neutralLow': [0.08, by(1.13), 0.30 + dz],
    'center': [0.0, by(1.23), 0.33 + dz], 'fs': [0.14, by(1.33), 0.30 + dz], 'ahead': [0.06, by(1.33), 0.5 + dz],
    'rest': [0.2, pelvis_y - 0.06, 0.06 + dz], 'lap': [0.1, pelvis_y + 0.06, 0.2 + dz],
}
dims = {
    'hipY': pelvis_y, 'spineY': float(bone('spine_01')[1]), 'chestY': float(bone('spine_03')[1]), 'neckY': neck_y,
    'headPivotY': float(bone('head')[1]), 'headCenterY': eye_y - 0.008,
    'clavX': float(clav[0]), 'clavY': float(clav[1]), 'clavZ': float(clav[2]),
    'shoulderX': float(sh[0]), 'shoulderY': float(sh[1]), 'shoulderZ': float(sh[2]),
    'upperArm': float(np.linalg.norm(el - sh)), 'foreArm': float(np.linalg.norm(wr - el)),
}
json.dump({'dims': dims, 'locations': {k: [round(float(x), 4) for x in v] for k, v in loc.items()}}, open(os.path.join(out, 'profile.json'), 'w'), indent=1)
print('profile: eyeY %.3f mouthY %.3f chinBottom %.3f topY %.3f earX %.3f arm %.3f/%.3f' % (eye_y, mouth_y, chin_bottom, top_y, ear_x, dims['upperArm'], dims['foreArm']))
