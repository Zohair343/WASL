// Pose solver: turns phonological sign parameters (location, palm orientation,
// contact point, handshape) into joint rotations via analytic two-bone IK for
// the arms and direct orientation of the wrists.
//
// "Side-relative" body frame used by sign data, for a given hand:
//   x = lateral, positive towards that hand's own side ("out"),
//   y = up, z = forward (away from the signer's chest, towards the viewer).
import 'dart:math' as math;

import 'package:vector_math/vector_math_64.dart';

import '../scene.dart';
import 'handshapes.dart';
import 'rig.dart';

const _hc = 1.607; // AARIZ procedural rig: head centre height

Map<String, List<double>> _procedural() => {
  'top': [0, _hc + 0.135, 0.02],
  'forehead': [0, _hc + 0.07, 0.112],
  'temple': [0.095, _hc + 0.045, 0.06],
  'eye': [0.036, _hc + 0.008, 0.112],
  'nose': [0, _hc - 0.02, 0.13],
  'cheek': [0.068, _hc - 0.03, 0.09],
  'ear': [0.108, _hc - 0.004, 0.0],
  'mouth': [0, _hc - 0.06, 0.112],
  'chin': [0, _hc - 0.098, 0.096],
  'jaw': [0.06, _hc - 0.07, 0.07],
  'neck': [0, DIMS.neckY - 0.01, 0.06],
  'shoulder': [0.16, DIMS.shoulderY + 0.02, 0.05],
  'chest': [0, DIMS.chestY + 0.07, 0.125],
  'chestSide': [0.085, DIMS.chestY + 0.06, 0.12],
  'heart': [-0.06, DIMS.chestY + 0.05, 0.12],
  'stomach': [0, DIMS.spineY + 0.04, 0.115],
  'waist': [0.13, DIMS.hipY + 0.06, 0.09],
  'neutral': [0.08, DIMS.chestY - 0.04, 0.33],
  'neutralHigh': [0.08, DIMS.chestY + 0.12, 0.33],
  'neutralLow': [0.08, DIMS.chestY - 0.14, 0.3],
  'center': [0, DIMS.chestY - 0.04, 0.33],
  'fs': [0.14, DIMS.chestY + 0.06, 0.3],
  'ahead': [0.06, DIMS.chestY + 0.06, 0.5],
  'rest': [0.2, DIMS.hipY - 0.06, 0.06],
  'lap': [0.1, DIMS.hipY + 0.06, 0.2],
};

/// Body/face landmark table in side-relative coordinates (see file header).
Map<String, List<double>> locations = _procedural();

/// Applies another character's measurements ([dims] + landmark table); `null` restores the procedural AARIZ rig.
void useRigProfile(Dims? dims, Map<String, List<double>>? landmarks) {
  DIMS = dims ?? const Dims();
  locations = landmarks ?? _procedural();
}

const _dirs = {
  'up': [0.0, 1.0, 0.0],
  'down': [0.0, -1.0, 0.0],
  'fwd': [0.0, 0.0, 1.0],
  'back': [0.0, 0.0, -1.0],
  'out': [1.0, 0.0, 0.0],
  'in': [-1.0, 0.0, 0.0],
};

/// Parse an orientation like "fwd", "up-in" or [x,y,z] into a side-relative unit vector.
Vector3 parseDir(dynamic spec) {
  if (spec is List) {
    return Vector3(spec[0].toDouble(), spec[1].toDouble(), spec[2].toDouble()).normalized();
  }
  final v = Vector3.zero();
  for (final part in spec.toString().split('-')) {
    final d = _dirs[part];
    if (d == null) throw ArgumentError('Unknown direction "$part" in "$spec"');
    v.add(Vector3(d[0], d[1], d[2]));
  }
  if (v.length2 < 1e-6) throw ArgumentError('Degenerate direction "$spec"');
  return v.normalized();
}

bool isValidDir(dynamic spec) {
  try {
    parseDir(spec);
    return true;
  } catch (_) {
    return false;
  }
}

/// Side-relative vector -> avatar root space. Right hand: out = -X.
Vector3 sideToRoot(Vector3 v, String side) => Vector3(v.x * (side == 'R' ? -1.0 : 1.0), v.y, v.z);

const contacts = [
  'palm',
  'back',
  'fingertips',
  'indexTip',
  'middleTip',
  'pinkyTip',
  'thumbTip',
  'thumbSide',
  'pinkySide',
  'wrist',
  'knuckles',
  'heel',
  'indexSide',
];

class ResolvedHand {
  ResolvedHand(this.wrist, this.quat, this.angles, this.elbow);
  final Vector3 wrist;
  final Quaternion quat;
  final List<double> angles;
  final double elbow;
}

class HandState {
  Vector3 wrist = Vector3.zero();
  Quaternion quat = Quaternion.identity();
  List<double> angles = List.filled(shapeSize, 0.0);
}

class PoseSolver {
  PoseSolver(this.rig) : J = rig.joints;
  final Rig rig;
  final Map<String, Node> J;
  final Map<String, List<double>> _shapeCache = {};
  final Map<String, Vector3> _contactCache = {};
  bool mirror = false; // left-handed signer: dominant hand becomes the left hand
  final Map<String, HandState> lastHand = {'R': HandState(), 'L': HandState()};

  String physical(String logical) {
    if (!mirror) return logical;
    return logical == 'R' ? 'L' : 'R';
  }

  List<double> shape(String side, String name) => _shapeCache.putIfAbsent('$side|$name', () => resolveShape(rig, side, name));

  /// Contact point in the hand joint's local frame, for explicit finger [angles].
  Vector3 contactFromAngles(String side, List<double> angles, String contact) {
    final P = DIMS;
    switch (contact) {
      case 'wrist':
        return Vector3.zero();
      case 'palm':
        return Vector3(0, P.palmLen * 0.55, P.palmThick * 0.5 + 0.004);
      case 'heel':
        return Vector3(0, P.palmLen * 0.12, P.palmThick * 0.5 + 0.004);
      case 'back':
        return Vector3(0, P.palmLen * 0.55, -P.palmThick * 0.5 - 0.004);
      case 'pinkySide':
        return Vector3((side == 'R' ? -1 : 1) * (P.palmWidth * 0.5 + 0.005), P.palmLen * 0.55, 0);
      case 'thumbSide':
      case 'indexSide':
        return Vector3((side == 'R' ? 1 : -1) * (P.palmWidth * 0.5 + 0.005), P.palmLen * 0.75, 0);
    }
    final hand = J['hand_$side']!;
    applyAngles(J, side, angles);
    hand.updateWorldMatrix(parents: true, kids: true);
    final name = contact == 'fingertips' ? 'middleTip' : (contact == 'knuckles' ? null : contact);
    final Vector3 world = name != null ? J['${name}_$side']!.worldPosition() : J['middle2_$side']!.localToWorld(Vector3(0, 0, -0.012));
    return hand.worldToLocal(world);
  }

  /// Cached variant for a named handshape (hand-local, independent of the body pose).
  Vector3 contactLocal(String side, String shapeName, String contact) {
    final key = '$side|$shapeName|$contact';
    final cached = _contactCache[key];
    if (cached != null) return cached.clone();
    final v = contactFromAngles(side, shape(side, shapeName), contact);
    _contactCache[key] = v.clone();
    return v;
  }

  Vector3 locationPoint(dynamic loc, String side) {
    if (loc is Map) {
      final otherLogical = loc['hand'] == 'dom' ? 'R' : 'L';
      final other = physical(otherLogical);
      final st = lastHand[other]!;
      final local = contactFromAngles(other, st.angles, (loc['at'] ?? 'palm') as String);
      return qrot(st.quat, local) + st.wrist;
    }
    final List base = loc is List ? loc : (locations[loc] ?? (throw ArgumentError('Unknown location $loc')));
    return sideToRoot(Vector3(base[0].toDouble(), base[1].toDouble(), base[2].toDouble()), side);
  }

  /// Resolve one hand keyframe spec into a concrete target in root space.
  ResolvedHand resolveHand(Map<String, dynamic> spec, String side) {
    final hsName = (spec['hs'] ?? 'relaxed') as String;
    final angles = shape(side, hsName);
    final fing = sideToRoot(parseDir(spec['fing'] ?? 'up'), side);
    final palm = sideToRoot(parseDir(spec['palm'] ?? 'fwd'), side);
    if (fing.dot(palm).abs() > 0.98) {
      palm
        ..add(sideToRoot(Vector3(0, 0, 1), side))
        ..normalize();
    }
    final quat = basisQuat(fing, palm);
    final point = locationPoint(spec['loc'] ?? 'neutral', side);
    final off = spec['off'];
    if (off != null) {
      point.add(sideToRoot(Vector3((off[0] as num).toDouble(), (off[1] as num).toDouble(), (off[2] as num).toDouble()), side));
    }
    final local = contactLocal(side, hsName, (spec['contact'] ?? 'palm') as String);
    final wrist = point - qrot(quat, local);
    return ResolvedHand(wrist, quat, angles, ((spec['elbow'] ?? 0) as num).toDouble());
  }

  /// Apply a full hand pose (root-space wrist + orientation + finger angles) via IK.
  void applyHand(String side, Vector3 wristIn, Quaternion quat, List<double> angles, double elbowBias) {
    final D = DIMS;
    final root = rig.root;
    final s = side == 'R' ? -1.0 : 1.0;
    applyAngles(J, side, angles);

    // keep the wrist out of the torso / head volume
    final w = wristIn.clone();
    final ty = ((w.y - D.hipY) / (D.neckY - D.hipY)).clamp(0.0, 1.0);
    final torsoFront = 0.055 + 0.07 * math.sin(math.pi * math.min(ty * 0.95 + 0.1, 1.0)) + 0.03;
    if (w.x.abs() < 0.17 && w.y > D.hipY - 0.05 && w.y < D.neckY && w.z < torsoFront) w.z = torsoFront;

    // clavicle shrug when the hand is high
    final clav = J['clavicle_$side']!;
    final lift = ((w.y - D.shoulderY) / 0.25).clamp(0.0, 1.0);
    clav.setEuler(0, -s * 0.06 * lift, s * 0.16 * lift);

    root.updateWorldMatrix(kids: true);
    final shoulder = J['shoulder_$side']!;
    final S = shoulder.worldPosition();
    final W = root.localToWorld(w);
    final a = D.upperArm, b = D.foreArm;
    final dv = W - S;
    var d = dv.length;
    d = d.clamp((a - b).abs() + 1e-3, a + b - 1e-4).toDouble();
    final u = dv.normalized();

    final rootQ = root.worldQuaternion();
    final high = ((w.y - D.chestY) / 0.3).clamp(0.0, 1.0);
    final natural = qrot(rootQ, Vector3(s * (0.5 + elbowBias + 0.2 * high), -1, -0.2 + 0.25 * high).normalized());
    final fingWorld = qrot(rootQ * quat, Vector3(0, 1, 0));
    final fwdWorld = qrot(rootQ, Vector3(0, 0, 1));
    final alignW = 0.38 * (1 + 2 * fingWorld.dot(fwdWorld)).clamp(0.0, 1.0);
    final ideal = W.clone()..addScaled(fingWorld, -b);
    ideal.y = math.min(ideal.y, W.y - 0.14);
    final align = (ideal - S).normalized();
    final pole = natural * (1 - alignW) + align * alignW;
    final n = pole - u * pole.dot(u);
    if (n.length2 < 1e-8) n.setFrom(natural);
    n.normalize();
    final cosA = (a * a + d * d - b * b) / (2 * a * d);
    final sinA = math.sqrt(math.max(0.0, 1 - cosA * cosA));
    final E = S + u * (a * cosA) + n * (a * sinA);
    final Wc = S + u * d;

    _setWorldAim(J['upperArm_$side']!, E - S, n);
    _setWorldAim(J['lowerArm_$side']!, Wc - E, n);
    final hand = J['hand_$side']!;
    hand.parent!.updateWorldMatrix(parents: true);
    final parentQ = hand.parent!.worldQuaternion();
    final worldQ = rootQ * quat;
    hand.quaternion = parentQ.inverted() * worldQ;
    hand.updateWorldMatrix(kids: true);
  }

  void setHand(String side, Vector3 wrist, Quaternion quat, List<double> angles, double elbow) {
    applyHand(side, wrist, quat, angles, elbow);
    final st = lastHand[side]!;
    st.wrist = wrist.clone();
    st.quat = quat.clone();
    st.angles = List<double>.from(angles);
  }
}

void _setWorldAim(Node j, Vector3 dir, Vector3 bendNormal) {
  final Y = dir.normalized();
  final X = Y.cross(bendNormal).normalized();
  final Z = X.cross(Y).normalized();
  final worldQ = Quaternion.fromRotation(Matrix3.columns(X, Y, Z));
  j.parent!.updateWorldMatrix(parents: true);
  final pq = j.parent!.worldQuaternion();
  j.quaternion = pq.inverted() * worldQ;
  j.updateWorldMatrix(kids: true);
}

// ---------------------------------------------------------------------------
// Face & head (non-manual signals)

const Map<String, Map<String, double>> mouths = {
  'neutral': {'w': 1, 'open': 0, 'smile': 0.15, 'round': 0},
  'smile': {'w': 1.12, 'open': 0.05, 'smile': 1, 'round': 0},
  'open': {'w': 0.95, 'open': 0.8, 'smile': 0, 'round': 0},
  'o': {'w': 0.6, 'open': 0.55, 'smile': 0, 'round': 1},
  'oo': {'w': 0.55, 'open': 0.25, 'smile': 0, 'round': 1},
  'ee': {'w': 1.2, 'open': 0.25, 'smile': 0.5, 'round': 0},
  'pursed': {'w': 0.7, 'open': 0, 'smile': -0.1, 'round': 0.6},
  'frown': {'w': 0.95, 'open': 0, 'smile': -0.8, 'round': 0},
  'tense': {'w': 1.05, 'open': 0.1, 'smile': -0.3, 'round': 0},
};

class Face {
  Face({this.brows = 0, this.blink = 0, this.squint = 0, List<double>? gaze, Map<String, double>? mouth, List<double>? head})
    : gaze = gaze ?? [0, 0],
      mouth = mouth ?? Map<String, double>.from(mouths['neutral']!),
      head = head ?? [0, 0, 0];
  double brows, blink, squint;
  List<double> gaze;
  Map<String, double> mouth;
  List<double> head;
  Face copy() => Face(brows: brows, blink: blink, squint: squint, gaze: List.of(gaze), mouth: Map.of(mouth), head: List.of(head));
}

Face neutralFace() => Face();

void applyFace(Rig rig, Face f) {
  final J = rig.joints;
  final D = DIMS;
  for (final e in [('L', 1.0), ('R', -1.0)]) {
    final side = e.$1;
    final s = e.$2;
    final b = J['brow_$side']!;
    b.position.y = (D.headCenterY - D.headPivotY) + 0.008 + 0.03 + f.brows * 0.009;
    b.setEuler(0, 0, s * (f.brows < 0 ? f.brows * 0.28 : f.brows * 0.08));
    b.position.x = s * (0.039 + (f.brows < 0 ? f.brows * 0.004 : 0));
    final lid = J['lidMesh_$side']!;
    final closure = (math.max(f.blink, math.max(0.0, f.squint) * 0.35) - math.max(0.0, f.brows) * 0.08).clamp(-0.1, 1.0).toDouble();
    lid.setEuler(-0.8 + 2.3 * closure, 0, 0);
    J['eye_$side']!.setEuler(-f.gaze[1], f.gaze[0], 0);
  }
  final m = f.mouth;
  final P = rig.mouthParts;
  P.opening.scale.setValues(0.019 * m['w']! * (1 - 0.25 * m['round']!), 0.0035 + 0.014 * m['open']!, 0.008);
  P.lipU.scale.setValues(m['w']! * (1 - 0.3 * m['round']!), 0.25 + 0.4 * m['round']! + 0.35 * m['open']!, 1);
  P.lipU.position.y = 0.002 + 0.006 * m['open']!;
  final smile = math.max(0.0, m['smile']!);
  P.lipL.scale.setValues(m['w']! * (1 - 0.3 * m['round']!), 0.3 + 0.4 * m['round']! + 0.5 * m['open']! + 0.45 * smile, 1);
  P.lipL.position.y = -0.002 - 0.008 * m['open']! + 0.004 * smile;
  P.lipU.position.y -= 0.004 * math.max(0.0, -m['smile']!);
  const d2r = math.pi / 180;
  J['head']!.setEuler(f.head[0] * d2r, f.head[1] * d2r, f.head[2] * d2r);
  J['neck']!.setEuler(f.head[0] * 0.3 * d2r, f.head[1] * 0.3 * d2r, 0);
}
