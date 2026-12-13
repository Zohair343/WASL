import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math_64.dart' show Vector3;
import 'package:wasl/avatar/controller.dart';
import 'package:wasl/avatar/glb_model.dart';
import 'package:wasl/avatar/renderer.dart';
import 'package:wasl/engine/avatar/pose_solver.dart' show Face, mouths;
import 'package:wasl/engine/avatar/timeline.dart';

import 'helpers.dart';

Future<void> savePng(SoftRenderer r, String path) async {
  final buf = await ui.ImmutableBuffer.fromUint8List(Uint8List.fromList(r.pixels));
  final desc = ui.ImageDescriptor.raw(buf, width: r.width, height: r.height, pixelFormat: ui.PixelFormat.rgba8888);
  final img = (await (await desc.instantiateCodec()).getNextFrame()).image;
  File(path).writeAsBytesSync((await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
}

void main() {
  testWidgets('face expressions on the GLB character', (t) async {
    await t.runAsync(() async {
      final model = await AvatarModel.load((p) async => File(p).readAsBytesSync());
      avatar.ensure({}, model: model);
      final fr = avatar.framing('close');
      final cam = Camera()
        ..target = Vector3(fr.target[0], fr.target[1] + 0.02, fr.target[2])
        ..position = Vector3(fr.pos[0], fr.pos[1] + 0.02, fr.pos[2])
        ..fovDeg = 30;
      final light = LightRig.stage();
      final cases = <(String, void Function(Face))>[
        ('neutral', (f) {}),
        ('smile', (f) => f.mouth = {...mouths['smile']!}),
        ('open', (f) => f.mouth = {...mouths['open']!}),
        ('o', (f) => f.mouth = {...mouths['o']!}),
        ('frown', (f) => f.mouth = {...mouths['frown']!}),
        ('blink', (f) => f.blink = 1),
        ('browsUp', (f) => f.brows = 1),
        ('browsDown', (f) => f.brows = -1),
        ('gaze', (f) => f.gaze = [0.12, 0.05]),
      ];
      var i = 0;
      for (final c in cases) {
        avatar.tick(0.0);
        final face = avatar.animator!.currentPose['face'] as Face;
        face.blink = 0;
        face.brows = 0;
        face.gaze = [0, 0];
        face.mouth = {...mouths['neutral']!};
        c.$2(face);
        avatar.retarget!.apply(avatar.animator!);
        avatar.renderer!.render(cam, light, 400, 440);
        await savePng(avatar.renderer!, '/tmp/face_${i++}_${c.$1}.png');
      }
    });
  }, timeout: const Timeout(Duration(minutes: 5)));

  testWidgets('signs on the GLB character', (t) async {
    await t.runAsync(() async {
      final model = await AvatarModel.load((p) async => File(p).readAsBytesSync());
      avatar.ensure({}, model: model);
      final lib = makeLibrary();
      final fr = avatar.framing(Platform.environment['FRAMING'] ?? 'upper');
      final cam = Camera()
        ..target = Vector3(fr.target[0], fr.target[1], fr.target[2])
        ..position = Vector3(fr.pos[0], fr.pos[1], fr.pos[2])
        ..fovDeg = 30;
      final light = LightRig.stage();
      final shots = <(String, String, double)>[
        ('idle', '', 0),
        ('hello', 'HELLO', 0.9),
        ('mother', 'MOTHER', 0.9),
        ('thanks', 'THANK-YOU', 0.8),
        ('what', 'WHAT', 0.9),
        ('more', 'MORE', 0.9),
      ];
      var i = 0;
      for (final s in shots) {
        if (s.$2.isNotEmpty) {
          avatar.play([PlayItem(kind: 'sign', def: lib.get(s.$2), label: s.$2)]);
        }
        avatar.animator!.time = 0;
        avatar.tick(0.0);
        var elapsed = 0.0;
        while (elapsed < s.$3) {
          avatar.tick(1 / 30);
          elapsed += 1 / 30;
        }
        avatar.renderer!.render(cam, light, 520, 620);
        await savePng(avatar.renderer!, '/tmp/rt_${i++}_${s.$1}.png');
      }
    });
  }, timeout: const Timeout(Duration(minutes: 5)));
}
