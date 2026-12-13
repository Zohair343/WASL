import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:vector_math/vector_math_64.dart' show Vector3;

import 'package:flutter_test/flutter_test.dart';
import 'package:wasl/avatar/glb_model.dart';
import 'package:wasl/avatar/renderer.dart';

Future<void> savePng(SoftRenderer r, String path) async {
  final buf = await ui.ImmutableBuffer.fromUint8List(Uint8List.fromList(r.pixels));
  final desc = ui.ImageDescriptor.raw(buf, width: r.width, height: r.height, pixelFormat: ui.PixelFormat.rgba8888);
  final img = (await (await desc.instantiateCodec()).getNextFrame()).image;
  File(path).writeAsBytesSync((await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
}

void main() {
  testWidgets('render GLB rest pose', (t) async {
    await t.runAsync(() async {
      final sw = Stopwatch()..start();
      final model = await AvatarModel.load((p) async => File(p).readAsBytesSync());
      // ignore: avoid_print
      print('loaded: ${model.joints.length} joints, ${model.parts.length} parts, ${model.triangleCount} tris in ${sw.elapsedMilliseconds} ms');
      final r = SoftRenderer(null, skinParts: model.parts, jointCount: model.joints.length);
      final rig = LightRig.stage();
      for (final e in [
        ('full', [0.0, 1.0, 0.0], [0.0, 1.1, 4.2]),
        ('upper', [0.0, 1.45, 0.0], [0.0, 1.5, 1.9]),
        ('face', [0.0, 1.68, 0.0], [0.0, 1.7, 0.9]),
      ]) {
        final cam = Camera()
          ..target = Vector3(e.$2[0], e.$2[1], e.$2[2])
          ..position = Vector3(e.$3[0], e.$3[1], e.$3[2]);
        sw.reset();
        model.fillSkinMatrices(r.jointMatrices);
        r.render(cam, rig, 700, 900);
        // ignore: avoid_print
        print(
          '${e.$1}: render ${sw.elapsedMilliseconds} ms (transform ${r.msTransform.toStringAsFixed(1)} raster ${r.msRaster.toStringAsFixed(1)} shade ${r.msShade.toStringAsFixed(1)})',
        );
        await savePng(r, '/tmp/glb_${e.$1}.png');
      }
    });
  }, timeout: const Timeout(Duration(minutes: 3)));
}
