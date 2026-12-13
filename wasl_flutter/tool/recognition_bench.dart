// AOT micro-benchmark of the pure-Dart recognition stages (host CPU, NOT a phone):
//   dart compile exe tool/recognition_bench.dart -o /tmp/rbench && /tmp/rbench
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:wasl/engine/recognition/features.dart';
import 'package:wasl/engine/recognition/frame_convert.dart';
import 'package:wasl/engine/recognition/sign_model.dart';

String _s(List<int> us) {
  final v = [...us]..sort();
  return 'median ${(v[v.length ~/ 2] / 1000).toStringAsFixed(2)} ms  p95 ${(v[(v.length * 0.95).floor()] / 1000).toStringAsFixed(2)} ms  (n=${v.length})';
}

void main() {
  final rnd = Random(1);
  final model = SignModel.fromAssets(File('assets/recognition/sign_model.f32').readAsBytesSync(), File('assets/recognition/sign_model.json').readAsStringSync());
  final x = Float32List.fromList(List.generate(30 * 262, (_) => rnd.nextDouble() * 2 - 1));
  for (var i = 0; i < 20; i++) {
    model.predict(x);
  }
  final t = <int>[];
  for (var i = 0; i < 200; i++) {
    final sw = Stopwatch()..start();
    model.predict(x);
    t.add(sw.elapsedMicroseconds);
  }
  print('classifier forward (30x262 -> 48):   ${_s(t)}');

  final raw = [for (var i = 0; i < 60; i++) Float32List.fromList(List.generate(321, (_) => rnd.nextDouble()))];
  final tf = <int>[];
  for (var i = 0; i < 200; i++) {
    final sw = Stopwatch()..start();
    makeSample(raw, 0.75);
    tf.add(sw.elapsedMicroseconds);
  }
  print('make_sample (60-frame segment):      ${_s(tf)}');

  for (final (w, h, label) in [(720, 480, 'medium 720x480'), (1280, 720, 'high 1280x720')]) {
    final y = RawFramePlane(Uint8List(w * h)..fillRange(0, w * h, 120), w, 1);
    final u = RawFramePlane(Uint8List(w * h ~/ 2)..fillRange(0, w * h ~/ 2, 128), w, 2);
    for (final name in ['reference', 'fast']) {
      final tc = <int>[];
      for (var i = 0; i < 40; i++) {
        final sw = Stopwatch()..start();
        final fn = name == 'fast' ? convertFrame : convertFrameReference;
        resizeFrame(fn(format: FramePixelFormat.yuv420, width: w, height: h, planes: [y, u, u], rotation: 270));
        tc.add(sw.elapsedMicroseconds);
      }
      print('convert+rotate270+resize  $label  $name: ${_s(tc)}');
    }
  }
}
