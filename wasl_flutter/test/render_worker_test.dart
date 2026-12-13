import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math_64.dart' show Vector3;
import 'package:wasl/avatar/controller.dart';
import 'package:wasl/avatar/glb_model.dart';
import 'package:wasl/avatar/render_worker.dart';
import 'package:wasl/avatar/renderer.dart';

void main() {
  test('background isolate renders exactly what the synchronous renderer renders', () async {
    final model = await AvatarModel.load((p) async => File(p).readAsBytesSync());
    avatar.ensure({}, model: model);
    final worker = await RenderWorker.spawn(model);
    final fr = avatar.framing('upper');
    final cam = Camera()
      ..target = Vector3(fr.target[0], fr.target[1], fr.target[2])
      ..position = Vector3(fr.pos[0], fr.pos[1], fr.pos[2])
      ..fovDeg = 30;
    avatar.tick(0.5);
    final frame = await worker.render(avatar.skinMatrices(), cam, 300, 360);
    avatar.renderSync(cam, 300, 360);
    final a = frame.pixels, b = avatar.renderer!.pixels;
    expect(frame.width, 300);
    expect(a.length, b.length);
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) diff++;
    }
    expect(diff, 0, reason: 'worker and synchronous output differ in $diff bytes');
    expect(a.any((v) => v != 0), isTrue);
    worker.dispose();
  });
}
