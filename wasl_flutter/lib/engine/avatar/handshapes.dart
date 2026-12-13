// Handshape library: finger articulation only. Angles are degrees.
//   fingers: [mcpFlex, pipFlex, dipFlex, spread]
//   thumb:   cmc [flex, swing, roll], mcp, ip   or  { touch, seed } solved with CCD IK.
import 'dart:math' as math;

import 'package:vector_math/vector_math_64.dart';

import '../scene.dart';
import 'rig.dart';

class ThumbDef {
  const ThumbDef(this.cmc, this.mcp, this.ip, {this.touch});
  final List<double> cmc;
  final double mcp, ip;
  final String? touch;
}

class HandshapeDef {
  const HandshapeDef(this.fingers, this.thumb, [this.label]);
  final List<List<double>> fingers; // index, middle, ring, pinky
  final ThumbDef thumb; // for `touch` shapes this is the seed pose
  final String? label;
}

const _ext = [0.0, 0.0, 0.0];
const _fist = [88.0, 100.0, 62.0];
const _bent = [82.0, 4.0, 2.0];
const _curve = [28.0, 42.0, 26.0];
const _hook = [12.0, 92.0, 58.0];
const _claw = [22.0, 58.0, 38.0];

const _tRelaxed = ThumbDef([4, 4, 0], 10, 10);
const _tOut = ThumbDef([-6, -34, 6], 0, 0);
const _tSide = ThumbDef([-2, 26, 0], 4, 2);
const _tUp = ThumbDef([-14, 6, 0], -8, -6);
const _tAcross = ThumbDef([36, 30, -20], 34, 22);
const _tFist = ThumbDef([36, 18, -26], 48, 34);
const _tTuck = ThumbDef([44, 34, -26], 30, 20);
const _tCurved = ThumbDef([18, -18, -28], 12, 12);

List<double> _sp(List<double> a, double s) => [a[0], a[1], a[2], s];
List<double> _f(List<double> a) => [a[0], a[1], a[2], a.length > 3 ? a[3] : 0.0];

HandshapeDef _h(List<List<double>> f, ThumbDef t, [String? label]) => HandshapeDef(f.map(_f).toList(), t, label);

final Map<String, HandshapeDef> handshapes = {
  'relaxed': _h([
    [14, 22, 12, 3],
    [16, 24, 12, 0],
    [18, 26, 12, 3],
    [20, 28, 14, 6],
  ], _tRelaxed),
  'B': _h([_sp(_ext, 1), _ext, _sp(_ext, 1), _sp(_ext, 2)], _tAcross, 'B (flat hand)'),
  'openB': _h([_sp(_ext, 1), _ext, _sp(_ext, 1), _sp(_ext, 2)], _tSide, 'Open B (thumb alongside)'),
  'bentB': _h([_bent, _bent, _bent, _bent], _tSide, 'Bent B'),
  '5': _h([_sp(_ext, 12), _ext, _sp(_ext, 9), _sp(_ext, 18)], _tOut, '5 (spread hand)'),
  'claw5': _h([_sp(_claw, 12), _claw, _sp(_claw, 9), _sp(_claw, 16)], _tCurved, 'Claw 5'),
  'bent5': _h([_sp(_bent, 10), _bent, _sp(_bent, 8), _sp(_bent, 14)], _tOut, 'Bent 5'),
  'A': _h([_fist, _fist, _fist, _fist], _tSide, 'A'),
  'S': _h([_fist, _fist, _fist, _fist], _tFist, 'S (fist)'),
  '10': _h([_fist, _fist, _fist, _fist], _tUp, '10 (thumb up)'),
  '1': _h([_ext, _fist, _fist, _fist], _tFist, '1 (index)'),
  'L': _h([_ext, _fist, _fist, _fist], _tOut, 'L'),
  'G': _h(
    [
      [8, 0, 0, 0],
      _fist,
      _fist,
      _fist,
    ],
    const ThumbDef([-4, 4, -8], 0, 0),
    'G',
  ),
  'X': _h([_hook, _fist, _fist, _fist], _tFist, 'X (hooked index)'),
  'C': _h([_curve, _curve, _curve, _curve], _tCurved, 'C'),
  'O': _h(
    [
      [42, 58, 34, 2],
      [46, 60, 36, 0],
      [50, 62, 36, 2],
      [54, 62, 36, 4],
    ],
    const ThumbDef([18, -18, -28], 12, 12, touch: 'indexTip'),
    'O',
  ),
  'flatO': _h(
    [
      [62, 24, 14, 2],
      [64, 24, 14, 0],
      [64, 24, 14, 2],
      [66, 24, 14, 4],
    ],
    const ThumbDef([18, -18, -28], 12, 12, touch: 'indexTip'),
    'Flat O',
  ),
  'D': _h(
    [
      _ext,
      [48, 66, 40, 0],
      [52, 66, 40, 0],
      [56, 64, 38, 2],
    ],
    const ThumbDef([18, -18, -28], 12, 12, touch: 'middleTip'),
    'D',
  ),
  'F': _h(
    [
      [44, 56, 36, 0],
      _sp(_ext, 2),
      _sp(_ext, 8),
      _sp(_ext, 14),
    ],
    const ThumbDef([18, -18, -28], 12, 12, touch: 'indexTip'),
    'F',
  ),
  'E': _h(
    [
      [62, 104, 72, 0],
      [64, 104, 72, 0],
      [66, 104, 72, 0],
      [68, 100, 70, 0],
    ],
    _tTuck,
    'E',
  ),
  'H': _h(
    [
      [0, 0, 0, -1],
      [0, 0, 0, 0],
      _fist,
      _fist,
    ],
    _tFist,
    'H / U',
  ),
  'V': _h([_sp(_ext, 11), _sp(_ext, 11), _fist, _fist], _tFist, 'V (2)'),
  'bentV': _h(
    [
      [14, 82, 54, 10],
      [14, 82, 54, 10],
      _fist,
      _fist,
    ],
    _tFist,
    'Bent V',
  ),
  'R': _h(
    [
      [0, 0, 0, -9],
      [4, 0, 0, 12],
      _fist,
      _fist,
    ],
    _tFist,
    'R (crossed fingers)',
  ),
  'K': _h(
    [
      _sp(_ext, 6),
      [40, 0, 0, 8],
      _fist,
      _fist,
    ],
    const ThumbDef([10, 6, -24], 0, 0),
    'K / P',
  ),
  'W': _h([_sp(_ext, 12), _sp(_ext, 2), _sp(_ext, 10), _fist], const ThumbDef([36, 18, -26], 48, 34, touch: 'pinkyMid'), 'W (6)'),
  '3': _h([_sp(_ext, 11), _sp(_ext, 10), _fist, _fist], _tOut, '3'),
  '4': _h([_sp(_ext, 10), _sp(_ext, 2), _sp(_ext, 8), _sp(_ext, 14)], _tAcross, '4'),
  '7': _h(
    [
      _sp(_ext, 10),
      _sp(_ext, 4),
      [48, 64, 40, 2],
      _sp(_ext, 14),
    ],
    const ThumbDef([18, -18, -28], 12, 12, touch: 'ringTip'),
    '7',
  ),
  '8': _h(
    [
      _sp(_ext, 12),
      [46, 64, 40, 0],
      _sp(_ext, 6),
      _sp(_ext, 14),
    ],
    const ThumbDef([18, -18, -28], 12, 12, touch: 'middleTip'),
    '8',
  ),
  'N2open': _h(
    [
      [0, 0, 0, -1],
      [0, 0, 0, 0],
      _fist,
      _fist,
    ],
    _tOut,
    'Open N (index+middle with thumb out)',
  ),
  'N2closed': _h(
    [
      [62, 38, 20, 0],
      [64, 38, 20, 0],
      _fist,
      _fist,
    ],
    const ThumbDef([18, -18, -28], 12, 12, touch: 'indexTip'),
    'Closed N (index+middle on thumb)',
  ),
  'I': _h([_fist, _fist, _fist, _sp(_ext, 6)], _tFist, 'I'),
  'Y': _h([_fist, _fist, _fist, _sp(_ext, 20)], _tOut, 'Y'),
  'ILY': _h([_sp(_ext, 6), _fist, _fist, _sp(_ext, 20)], _tOut, 'I-L-Y'),
  'M': _h(
    [
      [70, 80, 40, 0],
      [70, 80, 40, 0],
      [70, 80, 40, 0],
      _fist,
    ],
    const ThumbDef([52, 40, -30], 22, 10),
    'M',
  ),
  'N': _h(
    [
      [70, 80, 40, 0],
      [70, 80, 40, 0],
      _fist,
      _fist,
    ],
    const ThumbDef([48, 34, -28], 22, 10),
    'N',
  ),
  'T': _h(
    [
      [66, 90, 50, 0],
      _fist,
      _fist,
      _fist,
    ],
    const ThumbDef([40, 26, -24], 18, 6),
    'T',
  ),
};

bool hasHandshape(String name) => handshapes.containsKey(name);

const _d2r = math.pi / 180;
const _spreadDir = {'index': 1.0, 'middle': 0.35, 'ring': -1.0, 'pinky': -1.0};

/// A resolved handshape is a flat list of joint angles (radians): 4 fingers x
/// [mcp, pip, dip, spread] followed by thumb [cmcX, roll, swing, mcp, ip].
const shapeSize = 21;

void applyAngles(Map<String, Node> J, String side, List<double> a) {
  final ts = side == 'R' ? 1.0 : -1.0;
  for (var i = 0; i < fingerNames.length; i++) {
    final fn = fingerNames[i];
    final o = i * 4;
    J['${fn}1_$side']!.setEuler(a[o], 0, -ts * _spreadDir[fn]! * a[o + 3], EulerOrder.zxy);
    J['${fn}2_$side']!.setEuler(a[o + 1], 0, 0);
    J['${fn}3_$side']!.setEuler(a[o + 2], 0, 0);
  }
  J['thumb1_$side']!.setEuler(a[16], ts * a[17], ts * a[18], EulerOrder.zxy);
  J['thumb2_$side']!.setEuler(a[19], 0, 0);
  J['thumb3_$side']!.setEuler(a[20], 0, 0);
}

List<double> _rawAngles(HandshapeDef def) {
  final a = List<double>.filled(shapeSize, 0);
  for (var i = 0; i < 4; i++) {
    final v = def.fingers[i];
    a[i * 4] = v[0] * _d2r;
    a[i * 4 + 1] = v[1] * _d2r;
    a[i * 4 + 2] = v[2] * _d2r;
    a[i * 4 + 3] = v[3] * _d2r;
  }
  final t = def.thumb;
  a[16] = t.cmc[0] * _d2r;
  a[17] = t.cmc[2] * _d2r;
  a[18] = t.cmc[1] * _d2r;
  a[19] = t.mcp * _d2r;
  a[20] = t.ip * _d2r;
  return a;
}

Vector3 _touchPoint(Map<String, Node> J, String side, String name) {
  final m = RegExp(r'^(index|middle|ring|pinky)(Tip|Mid)$').firstMatch(name);
  if (m == null) throw ArgumentError('Bad thumb touch target $name');
  if (m.group(2) == 'Tip') return J['${m.group(1)}Tip_$side']!.worldPosition();
  final j = J['${m.group(1)}2_$side']!;
  return j.localToWorld(Vector3(0, 0.014, 0.012));
}

Quaternion quatFromUnitVectors(Vector3 from, Vector3 to) {
  var r = from.dot(to) + 1;
  Quaternion q;
  if (r < 1e-9) {
    r = 0;
    if (from.x.abs() > from.z.abs()) {
      q = Quaternion(-from.y, from.x, 0, r);
    } else {
      q = Quaternion(0, -from.z, from.y, r);
    }
  } else {
    final c = from.cross(to);
    q = Quaternion(c.x, c.y, c.z, r);
  }
  return q..normalize();
}

void _solveThumbTouch(Map<String, Node> J, String side, Vector3 target) {
  final chain = [1, 2, 3].map((i) => J['thumb${i}_$side']!).toList();
  final tip = J['thumbTip_$side']!;
  for (var iter = 0; iter < 80; iter++) {
    for (var k = chain.length - 1; k >= 0; k--) {
      final j = chain[k];
      j.updateWorldMatrix(parents: true, kids: true);
      final jp = j.worldPosition();
      final tp = (tip.worldPosition() - jp).normalized();
      final tg = (target - jp).normalized();
      final q = quatFromUnitVectors(tp, tg);
      final qw = j.worldQuaternion();
      final local = qw.inverted() * q * qw;
      j.quaternion = j.quaternion * local;
      if (k > 0) {
        final e = eulerFromQuat(j.quaternion, EulerOrder.xyz);
        j.setEuler(e[0].clamp(-0.35, 1.75).toDouble(), 0, 0);
      }
    }
    if (tip.worldPosition().distanceTo(target) < 0.0015) break;
  }
}

/// Resolves a named handshape for one hand of [rig] into an angle array.
List<double> resolveShape(Rig rig, String side, String name) {
  final def = handshapes[name] ?? handshapes['relaxed']!;
  final J = rig.joints;
  final a = _rawAngles(def);
  applyAngles(J, side, a);
  if (def.thumb.touch != null) {
    final hand = J['hand_$side']!;
    hand.updateWorldMatrix(parents: true, kids: true);
    final target = _touchPoint(J, side, def.thumb.touch!);
    final palmN = qrot(hand.worldQuaternion(), Vector3(0, 0, 1));
    target.addScaled(palmN, 0.006);
    _solveThumbTouch(J, side, target);
    final t1 = J['thumb1_$side']!;
    final e = eulerFromQuat(t1.quaternion, EulerOrder.zxy);
    final ts = side == 'R' ? 1.0 : -1.0;
    a[16] = e[0];
    a[17] = ts * e[1];
    a[18] = ts * e[2];
    a[19] = eulerFromQuat(J['thumb2_$side']!.quaternion)[0];
    a[20] = eulerFromQuat(J['thumb3_$side']!.quaternion)[0];
  }
  return a;
}
