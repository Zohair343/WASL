// Retargets the procedural driver rig (which the IK solver, handshape library, timeline
// and animator all drive) onto the bones of a skinned character model.
//
// Idea: for every driven bone  R_model_world = R_driver_world * C  with a constant correction
//   C = F_rest⁻¹ · R_model_rest_world
// where F_rest is the orientation the *driver's* convention would give that bone in the model's rest
// pose (Y along the bone, Z = palm normal for hands/fingers, elbow-pole for arms, world axes for
// the torso/head). C absorbs the difference in bone axes between the two skeletons, so every
// sign, handshape, IK solve and idle motion plays on the model unchanged.
import 'dart:math' as math;

import 'package:vector_math/vector_math_64.dart';

import '../engine/avatar/animator.dart';
import '../engine/avatar/pose_solver.dart';
import '../engine/avatar/rig.dart';
import '../engine/scene.dart';
import 'glb_model.dart';

class _Pair {
  _Pair(this.driver, this.model, this.c);
  final Node driver;
  final Node model;
  final Quaternion c;
}

Quaternion _q(Quaternion a) => Quaternion.copy(a);

class ModelRetarget {
  ModelRetarget(this.rig, this.model) {
    _calibrate();
    _captureFaceRest();
  }

  final Rig rig;
  final AvatarModel model;
  final List<_Pair> _pairs = [];

  Vector3 _pos(String n) => model.j(n).worldPosition();

  // --- body / hands ------------------------------------------------------------------------------
  void _calibrate() {
    model.root.updateWorldMatrix(kids: true);
    void pair(String driver, String glb, Vector3 y, Vector3 zHint) {
      final d = rig.joints[driver], g = model.tryJ(glb);
      if (d == null || g == null) return;
      final frame = basisQuat(y, zHint);
      _pairs.add(_Pair(d, g, frame.inverted() * g.worldQuaternion()));
    }

    final axes = [Vector3(0, 1, 0), Vector3(0, 0, 1)];
    // torso + head: the driver's rest orientation is the world axes
    pair('hips', 'pelvis', axes[0], axes[1]);
    pair('spine', 'spine_02', axes[0], axes[1]);
    pair('chest', 'spine_04', axes[0], axes[1]);
    pair('neck', 'neck_01', axes[0], axes[1]);
    pair('head', 'head', axes[0], axes[1]);

    for (final side in ['L', 'R']) {
      final s = side.toLowerCase();
      final ts = side == 'R' ? 1.0 : -1.0;
      pair('clavicle_$side', 'clavicle_$s', axes[0], axes[1]);
      final back = Vector3(0, 0, -1);
      pair('upperArm_$side', 'upperarm_$s', _pos('lowerarm_$s') - _pos('upperarm_$s'), back);
      pair('lowerArm_$side', 'lowerarm_$s', _pos('hand_$s') - _pos('lowerarm_$s'), back);

      // hand frame: Y along the fingers, X towards the thumb (right hand) / away from it (left hand), Z = palm normal
      final hand = _pos('hand_$s');
      final hy = (_pos('middle_01_$s') - hand).normalized();
      var t = _pos('thumb_01_$s') - hand;
      t = (t - hy * t.dot(hy)).normalized();
      final hx = side == 'R' ? t : -t;
      final hz = hx.cross(hy).normalized();
      pair('hand_$side', 'hand_$s', hy, hz);

      for (final f in fingerNames) {
        for (var i = 1; i <= 3; i++) {
          final cur = _pos('${f}_0${i}_$s');
          final Vector3 dir = i < 3 ? _pos('${f}_0${i + 1}_$s') - cur : cur - _pos('${f}_0${i - 1}_$s');
          pair('$f${i}_$side', '${f}_0${i}_$s', dir, hz);
        }
      }
      // thumb: flexion direction as in the driver's thumb base frame (-ts*.75 across, .66 towards the palm)
      final flex = hx * (-ts * 0.75) + hz * 0.66;
      for (var i = 1; i <= 3; i++) {
        final cur = _pos('thumb_0${i}_$s');
        final Vector3 dir = i < 3 ? _pos('thumb_0${i + 1}_$s') - cur : cur - _pos('thumb_0${i - 1}_$s');
        pair('thumb${i}_$side', 'thumb_0${i}_$s', dir, flex);
      }
    }
    // parents before children (the model's joint list is depth-first)
    _pairs.sort((a, b) => model.joints.indexOf(a.model).compareTo(model.joints.indexOf(b.model)));
  }

  // --- face -------------------------------------------------------------------------------------
  final Map<Node, Vector3> _restPos = {};
  final Map<Node, Quaternion> _restQ = {};
  late final Quaternion _headRestWorld;
  late final List<Node> _brows, _lidUp, _lidLow, _jawGroup, _corners;
  late final double _lidOpening;
  late final Vector3 _hingeLocal;
  Node? _eyeL, _eyeR;
  late final Quaternion _eyeRestL, _eyeRestR;

  void _captureFaceRest() {
    final head = model.j('head');
    _headRestWorld = head.worldQuaternion();
    List<Node> byPrefix(List<String> prefixes) => [
      for (final n in model.joints)
        if (prefixes.any((p) => n.name.startsWith(p))) n,
    ];
    _brows = byPrefix(['DEF-brow_', 'DEF-forehead_']);
    _lidUp = byPrefix(['DEF-lid_T_']);
    _lidLow = byPrefix(['DEF-lid_B_']);
    _jawGroup = byPrefix(['DEF-jaw', 'DEF-chin', 'DEF-lip_B_', 'DEF-teeth_B', 'DEF-tongue']);
    _corners = [
      for (final n in model.joints)
        if (n.name.startsWith('DEF-lip_') && n.name.endsWith('_001')) n,
    ];
    for (final n in [
      ..._brows,
      ..._lidUp,
      ..._lidLow,
      ..._jawGroup,
      ..._corners,
      ...byPrefix(['DEF-lip_T_']),
    ]) {
      _restPos[n] = n.position.clone();
      _restQ[n] = _q(n.quaternion);
    }
    _eyeL = model.tryJ('DEF-eye_L');
    _eyeR = model.tryJ('DEF-eye_R');
    for (final e in [_eyeL, _eyeR]) {
      if (e != null) {
        _restPos[e] = e.position.clone();
        _restQ[e] = _q(e.quaternion);
      }
    }
    _eyeRestL = _eyeL?.worldQuaternion() ?? Quaternion.identity();
    _eyeRestR = _eyeR?.worldQuaternion() ?? Quaternion.identity();
    double avgY(List<Node> l) => l.isEmpty ? 0 : l.map((n) => n.worldPosition().y).reduce((a, b) => a + b) / l.length;
    _lidOpening = (avgY(_lidUp) - avgY(_lidLow)).abs().clamp(0.004, 0.03).toDouble();
    final ear = model.landmarks['ear'] ?? [0.14, 1.76, 0.0];
    _hingeLocal = head.worldToLocal(Vector3(0, ear[1] - 0.02, ear[2]));
  }

  /// Moves [n] (a direct child of the head) to a world-space offset from its rest pose.
  void _place(Node n, Vector3 deltaWorld, [Quaternion? rotWorld]) {
    final parent = n.parent!;
    final pw = parent.world;
    final restWorld = pw.transformed3(_restPos[n]!);
    final target = restWorld + deltaWorld;
    n.position.setFrom(parent.worldToLocal(target));
    if (rotWorld != null) {
      final pq = parent.worldQuaternion();
      n.quaternion = pq.inverted() * rotWorld * pq * _restQ[n]!;
    }
  }

  void _applyFace(Face f) {
    final head = model.j('head');
    final dHead = head.worldQuaternion() * _headRestWorld.inverted(); // head rotation relative to rest
    Vector3 up(double d) => qrot(dHead, Vector3(0, d, 0));
    Vector3 right(double d) => qrot(dHead, Vector3(d, 0, 0));
    Vector3 fwd(double d) => qrot(dHead, Vector3(0, 0, d));

    // eyes (gaze): yaw gx about Y, pitch gy about X, expressed in head-relative axes
    final qEye = dHead * (Quaternion.axisAngle(Vector3(0, 1, 0), f.gaze[0]) * Quaternion.axisAngle(Vector3(1, 0, 0), -f.gaze[1]));
    for (final e in [(_eyeL, _eyeRestL), (_eyeR, _eyeRestR)]) {
      final n = e.$1;
      if (n == null) continue;
      final pq = n.parent!.worldQuaternion();
      n.quaternion = pq.inverted() * qEye * e.$2;
    }

    // brows
    for (final b in _brows) {
      final w = b.name.startsWith('DEF-brow_') ? 1.0 : 0.45;
      _place(b, up(f.brows * 0.016 * w));
    }
    // eyelids (blink + squint, as in the original applyFace)
    final closure = (math.max(f.blink, math.max(0.0, f.squint) * 0.35) - math.max(0.0, f.brows) * 0.08).clamp(-0.1, 1.0).toDouble();
    for (final l in _lidUp) {
      _place(l, up(-closure * _lidOpening * 0.9));
    }
    for (final l in _lidLow) {
      _place(l, up(closure * _lidOpening * 0.12));
    }

    // jaw: the lower-face bones swing about the jaw hinge (axis = the head's own X axis)
    final m = f.mouth;
    final open = (m['open'] ?? 0.0) * 0.34;
    final jawRot = Quaternion.axisAngle(qrot(dHead, Vector3(1, 0, 0)), open);
    final hingeCur = head.world.transformed3(_hingeLocal);
    for (final n in _jawGroup) {
      final restW = head.world.transformed3(_restPos[n]!);
      final moved = hingeCur + qrot(jawRot, restW - hingeCur);
      _place(n, moved - restW, jawRot);
    }

    // lip corners: smile / frown, pursing, width
    final smile = m['smile'] ?? 0.0, round = m['round'] ?? 0.0, w = (m['w'] ?? 1.0) - 1.0;
    for (final c in _corners) {
      final side = c.name.endsWith('_L_001') ? 1.0 : -1.0;
      final lower = _jawGroup.contains(c);
      final base = lower ? _currentDelta(c) : Vector3.zero();
      final dx = side * (smile * 0.010 + w * 0.012 - round * 0.014);
      _place(c, base + right(dx) + up(smile * 0.014) + fwd(round * 0.01), lower ? jawRot : null);
    }
  }

  Vector3 _currentDelta(Node n) {
    final restW = n.parent!.world.transformed3(_restPos[n]!);
    return n.parent!.world.transformed3(n.position) - restW;
  }

  // --- per frame --------------------------------------------------------------------------------
  /// Poses the model from the (already updated) driver rig and the animator's current face state.
  void apply(Animator animator) {
    final root = model.root;
    root.position.setFrom(rig.root.position);
    root.quaternion = _q(rig.root.quaternion);
    root.updateWorldMatrix(kids: true);
    for (final p in _pairs) {
      final w = p.driver.worldQuaternion() * p.c;
      final pq = p.model.parent!.worldQuaternion();
      p.model.quaternion = pq.inverted() * w;
      p.model.updateWorldMatrix(parents: true);
    }
    root.updateWorldMatrix(kids: true);
    final face = animator.currentPose['face'];
    if (face is Face) {
      _applyFace(face);
      root.updateWorldMatrix(kids: true);
    }
  }
}
