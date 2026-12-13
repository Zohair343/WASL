// Procedural humanoid rig for the WASL avatar ("AARIZ"): a joint hierarchy with
// rigid, smoothly overlapping capsule / lathe segments. Faithful port of the
// original rig.js (same dimensions, same conventions).
//
// Conventions (avatar root space, metres): +Y up, the character faces +Z,
// character's LEFT is +X, RIGHT is -X. Every limb/finger segment points along
// its joint's local +Y. Hand frame: +Y = finger direction, +Z = palm normal.
import 'dart:math' as math;

import 'package:vector_math/vector_math_64.dart';

import '../../avatar/mesh.dart';
import '../scene.dart';

const sides = ['R', 'L'];
const fingerNames = ['index', 'middle', 'ring', 'pinky'];

class FingerDims {
  const FingerDims(this.x, this.y, this.len, this.r);
  final double x, y, r;
  final List<double> len;
}

class Dims {
  const Dims([this._o = const {}]);
  final Map<String, double> _o;
  double get handScale => 1.12;
  double get hipY => _o['hipY'] ?? 0.98;
  double get spineY => _o['spineY'] ?? 1.08;
  double get chestY => _o['chestY'] ?? 1.27;
  double get neckY => _o['neckY'] ?? 1.475;
  double get headPivotY => _o['headPivotY'] ?? 1.515;
  double get headCenterY => _o['headCenterY'] ?? 1.607;
  double get clavX => _o['clavX'] ?? 0.025;
  double get clavY => _o['clavY'] ?? 1.43;
  double get clavZ => _o['clavZ'] ?? -0.015;
  double get shoulderX => _o['shoulderX'] ?? 0.178;
  double get shoulderY => _o['shoulderY'] ?? 1.425;
  double get shoulderZ => _o['shoulderZ'] ?? -0.015;
  double get upperArm => _o['upperArm'] ?? 0.29;
  double get foreArm => _o['foreArm'] ?? 0.255;
  double get palmLen => 0.088 * handScale;
  double get palmWidth => 0.082 * handScale;
  double get palmThick => 0.027 * handScale;
  Map<String, FingerDims> get finger => const {
    'index': FingerDims(0.0285, 0.088, [0.044, 0.026, 0.021], 0.0094),
    'middle': FingerDims(0.0095, 0.092, [0.049, 0.030, 0.022], 0.0096),
    'ring': FingerDims(-0.0100, 0.089, [0.046, 0.028, 0.021], 0.0091),
    'pinky': FingerDims(-0.0285, 0.081, [0.035, 0.021, 0.019], 0.0083),
  };
  List<double> get thumbBase => const [0.030, 0.020, 0.010];
  List<double> get thumbLen => const [0.040, 0.032, 0.027];
  double get thumbR => 0.0108;
  double get thigh => 0.46;
  double get shin => 0.45;
  double get hipWidth => 0.088;
}

/// Body proportions in use. The solver, the procedural rig and the landmark table all read this;
/// [useRigProfile] swaps it for another character's measurements.
Dims DIMS = const Dims();

const defaultLook = <String, String>{
  'skin': '#c98e6b',
  'shirt': '#0E5A45',
  'accent': '#C8553D',
  'pants': '#3A372E',
  'hair': '#1f1612',
  'shoes': '#3a2a20',
  'eyes': '#3b2a20',
};

class MouthParts {
  MouthParts(this.opening, this.lipU, this.lipL);
  final Node opening, lipU, lipL;
}

class Rig {
  Rig(this.root, this.joints, this.materials, this.mouthParts);
  final Node root;
  final Map<String, Node> joints;
  final Map<String, Material> materials;
  final MouthParts mouthParts;
  Node j(String name) => joints[name]!;

  void setLook(Map<String, String> look) {
    final m = {...defaultLook, ...look};
    materials['skin']!.setHex(m['skin']!);
    materials['shirt']!.setHex(m['shirt']!);
    materials['accent']!.setHex(m['accent']!);
    materials['pants']!.setHex(m['pants']!);
    materials['hair']!.setHex(m['hair']!);
    materials['brow']!.setHex(m['hair']!);
    materials['shoes']!.setHex(m['shoes']!);
    materials['iris']!.setHex(m['eyes']!);
    final skin = hexToLinear(m['skin']!);
    materials['nail']!.setFrom(skin + (Vector3.all(1) - skin) * 0.35);
  }
}

Material _mat(String hex, [double rough = 0.62]) => Material(hex, roughness: rough);

Node _joint(Map<String, Node> J, String name, Node parent, [double x = 0, double y = 0, double z = 0]) {
  final n = Node(name, parent);
  n.position.setValues(x, y, z);
  J[name] = n;
  return n;
}

Node _mesh(Node parent, Geometry g, Material m, {String name = 'mesh'}) {
  final n = Node(name, parent);
  n.geometry = g;
  n.material = m;
  return n;
}

Node _capsule(Node parent, double radius, double length, Material m, {int radial = 14, int caps = 6}) {
  final n = _mesh(
    parent,
    capsuleGeometry(radius, math.max(length, 0.0001), capSegments: caps, radialSegments: radial),
    m,
    name: 'capsule',
  );
  n.position.y = length / 2;
  return n;
}

final _geoCache = <String, Geometry>{};
Geometry _cached(String key, Geometry Function() make) => _geoCache.putIfAbsent(key, make);

Rig buildAvatar({Map<String, String> look = defaultLook, PixelTexture? emblem}) {
  final D = DIMS;
  final M = <String, Material>{
    'skin': _mat(look['skin'] ?? defaultLook['skin']!, 0.55),
    'shirt': _mat(look['shirt'] ?? defaultLook['shirt']!, 0.78),
    'accent': _mat(look['accent'] ?? defaultLook['accent']!, 0.6),
    'pants': _mat(look['pants'] ?? defaultLook['pants']!, 0.85),
    'hair': _mat(look['hair'] ?? defaultLook['hair']!, 0.7),
    'shoes': _mat(look['shoes'] ?? defaultLook['shoes']!, 0.6),
    'eyeWhite': _mat('#f6f4f2', 0.3),
    'iris': _mat(look['eyes'] ?? defaultLook['eyes']!, 0.35),
    'pupil': _mat('#0b0b0f', 0.2),
    'brow': _mat(look['hair'] ?? defaultLook['hair']!, 0.8),
    'mouth': _mat('#5a2a2a', 0.6),
    'lips': _mat('#b06a5c', 0.5),
    'nail': _mat('#e7b8a3', 0.35),
  };
  final J = <String, Node>{};
  final root = Node('avatar');

  // ---- Spine chain
  final hips = _joint(J, 'hips', root, 0, D.hipY, 0);
  final spine = _joint(J, 'spine', hips, 0, D.spineY - D.hipY, 0);
  final chest = _joint(J, 'chest', spine, 0, D.chestY - D.spineY, 0);
  final neck = _joint(J, 'neck', chest, 0, D.neckY - D.chestY, -0.01);
  final head = _joint(J, 'head', neck, 0, D.headPivotY - D.neckY, 0.005);

  // Torso (lathe, squashed in depth)
  const torsoPts = [
    [0.0, -0.17],
    [0.15, -0.17],
    [0.153, -0.1],
    [0.149, -0.04],
    [0.143, 0.04],
    [0.136, 0.12],
    [0.146, 0.20],
    [0.160, 0.27],
    [0.166, 0.32],
    [0.160, 0.36],
    [0.132, 0.393],
    [0.085, 0.418],
    [0.05, 0.43],
    [0.0, 0.432],
  ];
  final torso = _mesh(spine, _cached('torso', () => latheGeometry(torsoPts, 40)), M['shirt']!, name: 'torso');
  torso.scale.setValues(1, 1, 0.66);
  torso.position.y = -(D.spineY - D.hipY) + 0.02;

  // Collar
  final collar = _mesh(chest, _cached('collar', () => torusGeometry(0.05, 0.008, 10, 32)), M['accent']!, name: 'collar');
  collar.setEuler(math.pi / 2 - 0.12, 0, 0);
  collar.position.setValues(0, D.neckY - D.chestY - 0.035, 0.004);

  // WASL emblem badge on the chest
  if (emblem != null) {
    final badge = _mesh(chest, _cached('badge', () => circleGeometry(0.03, 32)), _mat('#FBF3E3', 0.6), name: 'badge');
    badge.position.setValues(0.075, 0.05, 0.103);
    badge.setEuler(0, 0.5, 0);
    final em = _mesh(badge, _cached('emblem', () => circleGeometry(0.026, 32)), Material('#FFFFFF', roughness: 0.7, map: emblem), name: 'emblem');
    em.position.z = 0.001;
  }

  // Neck + head
  final neckMesh = _capsule(neck, 0.046, 0.07, M['skin']!);
  neckMesh.position.y = 0.02;
  const headProfile = [
    [0.0, -0.128],
    [0.03, -0.126],
    [0.056, -0.112],
    [0.074, -0.088],
    [0.088, -0.052],
    [0.096, -0.012],
    [0.099, 0.03],
    [0.095, 0.066],
    [0.082, 0.096],
    [0.06, 0.117],
    [0.032, 0.129],
    [0.0, 0.133],
  ];
  final headMesh = _mesh(head, _cached('head', () => latheGeometry(headProfile, 48)), M['skin']!, name: 'headMesh');
  headMesh.scale.setValues(1, 1, 1.12);
  headMesh.position.setValues(0, D.headCenterY - D.headPivotY, 0);
  final hcy = D.headCenterY - D.headPivotY;
  // Hair cap + quiff
  final hair = _mesh(head, _cached('hair', () => sphereGeometry(1, 40, 24, thetaLength: math.pi * 0.56)), M['hair']!, name: 'hair');
  hair.scale.setValues(0.108, 0.146, 0.132);
  hair.position.setValues(0, hcy + 0.01, -0.006);
  hair.setEuler(-0.55, 0, 0);
  final quiff = _mesh(head, _cached('quiff', () => sphereGeometry(1, 28, 16)), M['hair']!, name: 'quiff');
  quiff.scale.setValues(0.085, 0.04, 0.085);
  quiff.position.setValues(0.01, hcy + 0.105, 0.02);
  quiff.setEuler(0.25, 0, -0.1);
  // Ears
  for (final s in [1.0, -1.0]) {
    final ear = _mesh(head, _cached('ear', () => sphereGeometry(1, 16, 12)), M['skin']!, name: 'ear');
    ear.scale.setValues(0.014, 0.03, 0.022);
    ear.position.setValues(s * 0.097, hcy - 0.004, -0.004);
  }
  // Nose
  final nose = _mesh(head, _cached('nose', () => sphereGeometry(1, 16, 12)), M['skin']!, name: 'nose');
  nose.scale.setValues(0.012, 0.018, 0.013);
  nose.position.setValues(0, hcy - 0.022, 0.104);

  // Eyes, lids, brows
  final eyeY = hcy + 0.008;
  const eyeX = 0.035, eyeZ = 0.088;
  for (final e in [('L', 1.0), ('R', -1.0)]) {
    final side = e.$1;
    final s = e.$2;
    final eye = _joint(J, 'eye_$side', head, s * eyeX, eyeY, eyeZ);
    _mesh(eye, _cached('sclera', () => sphereGeometry(0.0145, 20, 16)), M['eyeWhite']!);
    final iris = _mesh(eye, _cached('iris', () => sphereGeometry(0.0092, 16, 12)), M['iris']!);
    iris.position.z = 0.0118;
    iris.scale.z = 0.5;
    final pupil = _mesh(eye, _cached('pupil', () => sphereGeometry(0.0046, 12, 10)), M['pupil']!);
    pupil.position.z = 0.0152;
    pupil.scale.z = 0.4;
    final lidPivot = _joint(J, 'lid_$side', head, s * eyeX, eyeY, eyeZ);
    final lid = _mesh(lidPivot, _cached('lid', () => sphereGeometry(0.0153, 20, 10, thetaLength: math.pi * 0.5)), M['skin']!, name: 'lidMesh');
    lid.setEuler(-0.8, 0, 0);
    J['lidMesh_$side'] = lid;
    final browPivot = _joint(J, 'brow_$side', head, s * 0.039, eyeY + 0.03, 0.1);
    final brow = _mesh(browPivot, _cached('brow', () => capsuleGeometry(0.0045, 0.026, capSegments: 4, radialSegments: 8)), M['brow']!);
    brow.quaternion = quatFromEuler(0, s * 0.25, math.pi / 2 + s * 0.08); // rotation.z then y set separately in the original (XYZ order)
  }
  // Mouth
  final mouth = _joint(J, 'mouth', head, 0, hcy - 0.06, 0.1);
  final opening = _mesh(mouth, _cached('mouthOpen', () => sphereGeometry(1, 20, 12)), M['mouth']!);
  opening.scale.setValues(0.02, 0.004, 0.008);
  final lipU = _mesh(mouth, _cached('lipU', () => torusGeometry(0.018, 0.0042, 8, 20, arc: math.pi)), M['lips']!);
  lipU.scale.y = 0.25;
  final lipL = _mesh(mouth, _cached('lipL', () => torusGeometry(0.018, 0.0048, 8, 20, arc: math.pi)), M['lips']!);
  lipL.setEuler(0, 0, math.pi);
  lipL.scale.y = 0.3;

  // ---- Arms
  for (final e in [('L', 1.0), ('R', -1.0)]) {
    final side = e.$1;
    final s = e.$2;
    final clav = _joint(J, 'clavicle_$side', chest, s * D.clavX, D.clavY - D.chestY, D.clavZ);
    final shoulder = _joint(J, 'shoulder_$side', clav, s * (D.shoulderX - D.clavX), D.shoulderY - D.clavY, D.shoulderZ - D.clavZ);
    final ball = _mesh(shoulder, _cached('shoulderBall', () => sphereGeometry(0.044, 20, 16)), M['shirt']!);
    ball.position.setValues(-s * 0.012, -0.022, 0);
    final upper = _joint(J, 'upperArm_$side', shoulder);
    _capsule(upper, 0.042, D.upperArm, M['shirt']!);
    final lower = _joint(J, 'lowerArm_$side', upper, 0, D.upperArm, 0);
    final fore = _capsule(lower, 0.037, D.foreArm - 0.03, M['shirt']!);
    fore.scale.setValues(1, 1, 0.92);
    final cuff = _mesh(lower, _cached('cuff', () => cylinderGeometry(0.036, 0.04, 0.03, 18)), M['accent']!);
    cuff.position.y = D.foreArm - 0.03;
    final wrist = _capsule(lower, 0.026, 0.02, M['skin']!);
    wrist.position.y = D.foreArm - 0.02;
    final hand = _joint(J, 'hand_$side', lower, 0, D.foreArm, 0);
    _buildHand(hand, side, M, J);
  }

  // ---- Legs (static, mostly out of frame)
  final pelvis = _mesh(hips, _cached('pelvis', () => sphereGeometry(1, 28, 18)), M['pants']!);
  pelvis.scale.setValues(0.138, 0.11, 0.1);
  pelvis.position.y = -0.04;
  for (final e in [('L', 1.0), ('R', -1.0)]) {
    final side = e.$1;
    final s = e.$2;
    final thigh = _joint(J, 'thigh_$side', hips, s * D.hipWidth, -0.05, 0);
    thigh.setEuler(math.pi, 0, 0);
    _capsule(thigh, 0.078, D.thigh, M['pants']!);
    final shin = _joint(J, 'shin_$side', thigh, 0, D.thigh, 0);
    _capsule(shin, 0.06, D.shin, M['pants']!);
    final foot = _joint(J, 'foot_$side', shin, 0, D.shin + 0.02, 0);
    final shoe = _mesh(foot, _cached('shoe', () => roundedBoxGeometry(0.11, 0.08, 0.26, 3, 0.035)), M['shoes']!);
    shoe.position.setValues(0, 0.0, 0.05);
  }

  final rig = Rig(root, J, M, MouthParts(opening, lipU, lipL));
  rig.setLook(look);
  root.updateWorldMatrix(kids: true);
  return rig;
}

/// Rotation whose local +Y maps to [y] and local +Z to (z orthogonalised against y).
Quaternion basisQuat(Vector3 y, Vector3 z) {
  final Y = y.normalized();
  final Z = (z - Y * z.dot(Y)).normalized();
  final X = Y.cross(Z);
  final m = Matrix3.columns(X, Y, Z);
  return Quaternion.fromRotation(m);
}

void _buildHand(Node hand, String side, Map<String, Material> M, Map<String, Node> J) {
  final D = DIMS;
  final hs = D.handScale;
  final ts = side == 'R' ? 1.0 : -1.0;
  final palm = _mesh(hand, _cached('palm', () => roundedBoxGeometry(D.palmWidth, D.palmLen, D.palmThick, 4, D.palmThick * 0.48)), M['skin']!);
  palm.position.setValues(-ts * 0.002, D.palmLen / 2 + 0.004, 0);
  final thenar = _mesh(hand, _cached('thenar', () => sphereGeometry(1, 16, 12)), M['skin']!);
  thenar.scale.setValues(0.018 * hs, 0.03 * hs, 0.013 * hs);
  thenar.position.setValues(ts * 0.022 * hs, 0.03 * hs, 0.006 * hs);

  for (final f in fingerNames) {
    final fd = D.finger[f]!;
    Node parent = hand;
    var y = fd.y * hs;
    for (var i = 0; i < 3; i++) {
      final j = _joint(J, '$f${i + 1}_$side', parent, i == 0 ? ts * fd.x * hs : 0, y, 0);
      final L = fd.len[i] * hs;
      final r = fd.r * hs * (1 - i * 0.08);
      _capsule(j, r, L - (i == 2 ? r * 0.6 : 0), M['skin']!, radial: 8, caps: 3);
      if (i == 2) {
        final nail = _mesh(j, _cached('nail', () => sphereGeometry(1, 10, 8)), M['nail']!);
        nail.scale.setValues(r * 0.75, L * 0.32, r * 0.25);
        nail.position.setValues(0, L * 0.62, -r * 0.82);
      }
      parent = j;
      y = L;
    }
    _joint(J, '${f}Tip_$side', parent, 0, fd.len[2] * hs * 0.98, fd.r * hs * 0.25);
  }

  final tb = D.thumbBase;
  final thumbBase = _joint(J, 'thumbBase_$side', hand, ts * tb[0] * hs, tb[1] * hs, tb[2] * hs);
  thumbBase.quaternion = basisQuat(Vector3(ts * 0.50, 0.80, 0.30), Vector3(-ts * 0.75, 0.0, 0.66));
  Node parent = thumbBase;
  var y = 0.0;
  for (var i = 0; i < 3; i++) {
    final j = _joint(J, 'thumb${i + 1}_$side', parent, 0, y, 0);
    final L = D.thumbLen[i] * hs;
    final r = D.thumbR * hs * (1 - i * 0.12) * (i == 0 ? 1.15 : 1);
    _capsule(j, r, L - (i == 2 ? r * 0.6 : 0), M['skin']!, radial: 8, caps: 3);
    if (i == 2) {
      final nail = _mesh(j, _cached('nail', () => sphereGeometry(1, 10, 8)), M['nail']!);
      nail.scale.setValues(r * 0.75, L * 0.32, r * 0.25);
      nail.position.setValues(0, L * 0.62, -r * 0.82);
    }
    parent = j;
    y = L;
  }
  _joint(J, 'thumbTip_$side', parent, 0, D.thumbLen[2] * hs * 0.98, D.thumbR * hs * 0.25);
}
