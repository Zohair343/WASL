// Retargeting accuracy: the model's wrists / elbows / head must follow the driver rig that the IK
// solver poses, across many signs. (Distances in metres.)
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:wasl/avatar/controller.dart';
import 'package:wasl/avatar/glb_model.dart';
import 'package:wasl/engine/avatar/timeline.dart';

import 'helpers.dart';

void main() {
  test('model bones follow the driver rig for every sign in the pack', () async {
    final model = await AvatarModel.load((p) async => File(p).readAsBytesSync());
    avatar.ensure({}, model: model);
    final lib = makeLibrary();
    final rig = avatar.rig!;
    var worstWrist = 0.0, worstElbow = 0.0, sumWrist = 0.0, n = 0;
    String worstSign = '';
    for (final def in lib.all()) {
      avatar.play([PlayItem(kind: 'sign', def: def, label: def['id'] as String)]);
      final dur = avatar.animator!.timeline!.duration;
      for (var t = 0.0; t < dur; t += 1 / 15) {
        avatar.tick(1 / 15);
        for (final s in ['L', 'R']) {
          final d = rig.joints['hand_$s']!.worldPosition().distanceTo(model.j('hand_${s.toLowerCase()}').worldPosition());
          final e = rig.joints['lowerArm_$s']!.worldPosition().distanceTo(model.j('lowerarm_${s.toLowerCase()}').worldPosition());
          sumWrist += d;
          n++;
          worstElbow = math.max(worstElbow, e);
          if (d > worstWrist) {
            worstWrist = d;
            worstSign = '${def['id']}@${t.toStringAsFixed(2)} $s';
          }
        }
      }
    }
    // ignore: avoid_print
    print(
      'wrist error: mean ${(sumWrist / n * 100).toStringAsFixed(2)} cm, worst ${(worstWrist * 100).toStringAsFixed(1)} cm ($worstSign); worst elbow ${(worstElbow * 100).toStringAsFixed(1)} cm',
    );
    expect(sumWrist / n, lessThan(0.015), reason: 'mean wrist error');
    expect(worstWrist, lessThan(0.06), reason: 'worst wrist error $worstSign');
  });
}
