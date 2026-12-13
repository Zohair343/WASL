import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math_64.dart' show Vector3;
import 'package:wasl/avatar/controller.dart';
import 'package:wasl/avatar/glb_model.dart';
import 'package:wasl/avatar/renderer.dart';
import 'package:wasl/engine/avatar/timeline.dart';

import 'helpers.dart';

void main() {
  test('GLB frame cost (JIT; AOT is roughly 0.5x)', () async {
    final model = await AvatarModel.load((p) async => File(p).readAsBytesSync());
    avatar.ensure({}, model: model);
    final lib = makeLibrary();
    avatar.play([PlayItem(kind: 'sign', def: lib.get('HELLO'), label: 'HELLO')]);
    final fr = avatar.framing(Platform.environment['FR'] ?? 'home');
    final cam = Camera()
      ..target = Vector3(fr.target[0], fr.target[1], fr.target[2])
      ..position = Vector3(fr.pos[0], fr.pos[1], fr.pos[2])
      ..fovDeg = 34;
    final light = LightRig.stage();
    final r = avatar.renderer!;
    for (var i = 0; i < 8; i++) {
      avatar.tick(1 / 30);
      r.render(cam, light, int.parse(Platform.environment['W'] ?? '540'), int.parse(Platform.environment['H'] ?? '600'));
    }
    final sw = Stopwatch()..start();
    const n = 20;
    var tt = 0.0, tr = 0.0, ts = 0.0;
    for (var i = 0; i < n; i++) {
      avatar.tick(1 / 30);
      r.render(cam, light, int.parse(Platform.environment['W'] ?? '540'), int.parse(Platform.environment['H'] ?? '600'));
      tt += r.msTransform;
      tr += r.msRaster;
      ts += r.msShade;
    }
    final total = sw.elapsedMicroseconds / n / 1000;
    final sw2 = Stopwatch()..start();
    for (var i = 0; i < n; i++) {
      avatar.tick(1 / 30);
    }
    // ignore: avoid_print
    print(
      '540x600 total/frame ${total.toStringAsFixed(1)} ms | tick(anim+retarget) ${(sw2.elapsedMicroseconds / n / 1000).toStringAsFixed(1)} ms | transform ${(tt / n).toStringAsFixed(1)} raster ${(tr / n).toStringAsFixed(1)} shade ${(ts / n).toStringAsFixed(1)}',
    );
  });
}
