import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:wasl/avatar/renderer.dart';
import 'package:wasl/engine/avatar/animator.dart';
import 'package:wasl/engine/avatar/rig.dart';
import 'package:wasl/engine/avatar/timeline.dart';

import 'helpers.dart';

Future<void> savePng(SoftRenderer r, String path) async {
  final c = Future<ui.Image>(() async {
    final comp = await ui.ImmutableBuffer.fromUint8List(r.pixels);
    final desc = ui.ImageDescriptor.raw(comp, width: r.width, height: r.height, pixelFormat: ui.PixelFormat.rgba8888);
    final codec = await desc.instantiateCodec();
    return (await codec.getNextFrame()).image;
  });
  final img = await c;
  final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
  File(path).writeAsBytesSync(bytes!.buffer.asUint8List());
}

void main() {
  testWidgets('render avatar to png', (tester) async {
    await tester.runAsync(() async {
      final rig = buildAvatar();
      final anim = Animator(rig);
      final lib = makeLibrary();
      final r = SoftRenderer(rig.root);
      // ignore: avoid_print
      print('triangles: ${r.triangleCount}');
      final cam = Camera()
        ..position = Orbit.fromPose([0, 1.42, 1.9], [0, 1.36, 0.06]).position()
        ..target.setValues(0, 1.36, 0.06);
      final sw = Stopwatch()..start();
      r.render(cam, LightRig.stage(), 800, 900);
      // ignore: avoid_print
      print('first render ${sw.elapsedMilliseconds} ms');
      await savePng(r, '/tmp/render_idle.png');
      anim.load(compileTimeline([PlayItem(kind: 'sign', def: lib.get('HELLO'), label: 'HELLO')]));
      anim.update(0.9);
      sw.reset();
      for (var i = 0; i < 5; i++) {
        r.render(cam, LightRig.stage(), 800, 900);
      }
      // ignore: avoid_print
      print('avg render ${sw.elapsedMilliseconds / 5} ms at 800x900');
      await savePng(r, '/tmp/render_hello.png');
    });
  });
}
