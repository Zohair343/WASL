// Port of test/animation.test.mjs: rig skeleton, handshapes, IK accuracy for
// every sign keyframe, animator playback, left-handed mirroring.
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math_64.dart';
import 'package:wasl/engine/avatar/animator.dart';
import 'package:wasl/engine/avatar/handshapes.dart';
import 'package:wasl/engine/avatar/pose_solver.dart';
import 'package:wasl/engine/avatar/rig.dart';
import 'package:wasl/engine/avatar/timeline.dart';

import 'helpers.dart';

void main() {
  final lib = makeLibrary();
  final rig = buildAvatar();
  Vector3 wp(String n) => rig.joints[n]!.worldPosition();

  test('rig has a full skeleton with 3-joint fingers and thumbs on both hands', () {
    for (final s in ['R', 'L']) {
      for (final f in ['thumb', 'index', 'middle', 'ring', 'pinky']) {
        for (final i in [1, 2, 3]) {
          expect(rig.joints['$f${i}_$s'], isNotNull, reason: '$f${i}_$s');
        }
      }
      for (final j in ['clavicle', 'shoulder', 'upperArm', 'lowerArm', 'hand']) {
        expect(rig.joints['${j}_$s'], isNotNull);
      }
    }
    for (final j in ['hips', 'spine', 'chest', 'neck', 'head', 'brow_L', 'lid_R', 'eye_L', 'mouth']) {
      expect(rig.joints[j], isNotNull, reason: j);
    }
  });

  test("right hand is on the character's right (-X), thumb on the medial side when palm faces forward", () {
    final s = PoseSolver(rig);
    final r = s.resolveHand({'hs': '5', 'loc': 'neutral', 'palm': 'fwd', 'fing': 'up'}, 'R');
    s.setHand('R', r.wrist, r.quat, r.angles, 0);
    expect(wp('hand_R').x, lessThan(0));
    expect(wp('thumbTip_R').x, greaterThan(wp('pinkyTip_R').x));
  });

  test('every handshape resolves; thumb-touch shapes actually close the gap', () {
    for (final name in handshapes.keys) {
      for (final side in ['R', 'L']) {
        final a = resolveShape(rig, side, name);
        expect(a.every((v) => v.isFinite), isTrue, reason: name);
        final t = handshapes[name]!.thumb.touch;
        if (t != null && t.endsWith('Tip')) {
          rig.root.updateWorldMatrix(kids: true);
          final d = wp('thumbTip_$side').distanceTo(wp('${t}_$side'));
          expect(d, lessThan(0.02), reason: '$name/$side: thumb-to-$t gap ${(d * 100).toStringAsFixed(1)} cm');
        }
      }
    }
  });

  test('IK places the contact point on target for every reachable sign keyframe', () {
    final s = PoseSolver(rig);
    final maxReach = DIMS.upperArm + DIMS.foreArm;
    var checked = 0;
    final worst = <String>[];
    for (final def in lib.all()) {
      final tl = compileTimeline([PlayItem(kind: 'sign', def: def, label: def['id'] as String)]);
      for (final k in tl.tracks['L']!) {
        final r = s.resolveHand(k.v, 'L');
        s.setHand('L', r.wrist, r.quat, r.angles, 0);
      }
      for (final k in tl.tracks['R']!) {
        if (identical(k.v, restSpec)) continue;
        final l = tl.tracks['L']!.where((x) => x.t <= k.t).last;
        final lr = s.resolveHand(l.v, 'L');
        s.setHand('L', lr.wrist, lr.quat, lr.angles, 0);
        final r = s.resolveHand(k.v, 'R');
        s.setHand('R', r.wrist, r.quat, r.angles, 0);
        final reach = wp('shoulder_R').distanceTo(r.wrist);
        final err = wp('hand_R').distanceTo(r.wrist);
        if (reach < maxReach - 0.01) {
          expect(err, lessThan(0.03), reason: '${def['id']}: wrist error ${(err * 100).toStringAsFixed(1)} cm');
          checked++;
        } else {
          worst.add(def['id'] as String);
        }
      }
    }
    expect(checked, greaterThan(100), reason: 'checked $checked');
    expect(worst, isEmpty, reason: 'unreachable targets');
  });

  test('animator: play, pause, resume, speed, single-sign replay, end', () {
    final a = Animator(rig);
    final items = ['HELLO', 'THANK-YOU'].map((id) => PlayItem(kind: 'sign', def: lib.get(id), label: id)).toList();
    final tl = compileTimeline(items);
    final ended = <bool>[];
    a.on('ended', (e) => ended.add(e as bool));
    a.load(tl);
    a.update(0.5);
    expect((a.time - 0.5).abs(), lessThan(1e-9));
    a.pause();
    a.update(1);
    expect((a.time - 0.5).abs(), lessThan(1e-9), reason: 'paused time is frozen');
    a.play();
    a.setSpeed(2);
    a.update(0.25);
    expect((a.time - 1.0).abs(), lessThan(1e-9), reason: 'speed scales time');
    a.setSpeed(1);
    a.playSegment(1);
    expect(a.range, isNotNull);
    expect(a.time, greaterThanOrEqualTo(tl.segments[1].start - 0.2));
    for (var i = 0; i < 200 && a.playing; i++) {
      a.update(1 / 30);
    }
    expect(a.playing, isFalse);
    expect(ended.last, isTrue);
    a.replay();
    for (var i = 0; i < 400 && a.playing; i++) {
      a.update(1 / 30);
    }
    expect(ended.last, isFalse);
    rig.root.updateWorldMatrix(kids: true);
    expect(['hand_R', 'hand_L', 'head'].every((j) => wp(j).x.isFinite), isTrue);
  });

  test('left-handed mode mirrors the dominant hand', () {
    final a = Animator(rig);
    a.mirror = true;
    a.load(compileTimeline([PlayItem(kind: 'sign', def: lib.get('HELLO'), label: 'HELLO')]));
    a.update(0.9);
    rig.root.updateWorldMatrix(kids: true);
    expect(wp('hand_L').y, greaterThan(wp('hand_R').y + 0.2), reason: 'left hand is the one raised');
  });
}
