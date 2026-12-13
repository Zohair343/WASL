// Camera frame -> upright RGB: YUV420 (padded rows, pixelStride 1 and 2), NV21, BGRA, all rotations, mirror, and
// the 640 px resize, against an independent NumPy/OpenCV reference (FYP_Backend/mobile_export/make_golden.py).
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:wasl/engine/recognition/frame_convert.dart';

Uint8List _u8(Map e) => Uint8List.fromList(zlib.decode(base64.decode(e['z'] as String)));

void main() {
  final golden = jsonDecode(File('test/golden/recognition_golden.json').readAsStringSync()) as Map<String, dynamic>;

  test('convertFrame matches the reference for every format x rotation x mirror', () {
    final cases = (golden['frames'] as List).cast<Map<String, dynamic>>();
    expect(cases.length, 4 * 2 * 4);
    for (final c in cases) {
      final fmt = {'yuv420': FramePixelFormat.yuv420, 'nv21': FramePixelFormat.nv21, 'bgra8888': FramePixelFormat.bgra8888}[c['format']]!;
      final f = convertFrame(
        format: fmt,
        width: c['w'] as int,
        height: c['h'] as int,
        planes: [for (final p in (c['planes'] as List)) RawFramePlane(_u8(p['b'] as Map), p['row'] as int, p['px'] as int)],
        rotation: c['rotation'] as int,
        mirror: c['mirror'] as bool,
      );
      final exp = _u8(c['expected'] as Map);
      final es = ((c['expected'] as Map)['shape'] as List).cast<int>();
      final label = '${c['format']} rot=${c['rotation']} mirror=${c['mirror']}';
      expect([f.height, f.width], [es[0], es[1]], reason: label);
      var worst = 0;
      for (var i = 0; i < exp.length; i++) {
        final d = (f.rgb[i] - exp[i]).abs();
        if (d > worst) worst = d;
      }
      // YUV uses fixed-point coefficients (<= 1 level from the float reference); BGRA must be exact.
      expect(worst, lessThanOrEqualTo(fmt == FramePixelFormat.bgra8888 ? 0 : 1), reason: label);
    }
  });

  test('resizeFrame == cv2.resize(INTER_LINEAR) to 640 px wide (<= 1 level)', () {
    final r = golden['resize'] as Map<String, dynamic>;
    final src = RgbFrame(_u8(r['src'] as Map), r['w'] as int, r['h'] as int);
    final out = resizeFrame(src);
    expect([out.width, out.height], [r['ew'], r['eh']]);
    final exp = _u8(r['expected'] as Map);
    var worst = 0;
    for (var i = 0; i < exp.length; i++) {
      final d = (out.rgb[i] - exp[i]).abs();
      if (d > worst) worst = d;
    }
    // ignore: avoid_print
    print('resize max level diff vs OpenCV: $worst');
    expect(worst, lessThanOrEqualTo(1));
  });

  test('frames not wider than 640 are untouched', () {
    final f = RgbFrame(Uint8List(480 * 640 * 3), 480, 640);
    expect(identical(resizeFrame(f), f), isTrue);
  });

  test('fast convertFrame == slow reference, byte for byte (random frames, strides, rotations, mirror)', () {
    final rnd = Random(7);
    Uint8List rb(int n) => Uint8List.fromList(List.generate(n, (_) => rnd.nextInt(256)));
    for (final (w, h) in [(64, 48), (66, 40), (130, 72), (48, 64)]) {
      for (final rot in [0, 90, 180, 270]) {
        for (final mirror in [false, true]) {
          // yuv420 with padded rows, pixelStride 1 and 2
          for (final ps in [1, 2]) {
            final yr = w + 8, cr = (w ~/ 2) * ps + 6;
            final planes = [
              RawFramePlane(rb(yr * h), yr, 1),
              RawFramePlane(rb(cr * (h ~/ 2) + 2), cr, ps),
              RawFramePlane(rb(cr * (h ~/ 2) + 2), cr, ps),
            ];
            final a = convertFrame(format: FramePixelFormat.yuv420, width: w, height: h, planes: planes, rotation: rot, mirror: mirror);
            final b = convertFrameReference(format: FramePixelFormat.yuv420, width: w, height: h, planes: planes, rotation: rot, mirror: mirror);
            expect([a.width, a.height], [b.width, b.height]);
            expect(a.rgb, b.rgb, reason: 'yuv420 ${w}x$h rot=$rot mirror=$mirror ps=$ps');
          }
          final nv = [RawFramePlane(rb(w * h * 3 ~/ 2), w, 1)];
          expect(convertFrame(format: FramePixelFormat.nv21, width: w, height: h, planes: nv, rotation: rot, mirror: mirror).rgb,
              convertFrameReference(format: FramePixelFormat.nv21, width: w, height: h, planes: nv, rotation: rot, mirror: mirror).rgb,
              reason: 'nv21 ${w}x$h rot=$rot mirror=$mirror');
          final bg = [RawFramePlane(rb((w * 4 + 12) * h), w * 4 + 12, 4)];
          expect(convertFrame(format: FramePixelFormat.bgra8888, width: w, height: h, planes: bg, rotation: rot, mirror: mirror).rgb,
              convertFrameReference(format: FramePixelFormat.bgra8888, width: w, height: h, planes: bg, rotation: rot, mirror: mirror).rgb,
              reason: 'bgra ${w}x$h rot=$rot mirror=$mirror');
        }
      }
    }
  });

  test('resizeFrame handles several source sizes (portrait/landscape, edges) without error and keeps flat colour', () {
    for (final (w, h) in [(720, 1280), (1000, 700), (641, 481), (700, 2), (1280, 720)]) {
      final f = RgbFrame(Uint8List(w * h * 3)..fillRange(0, w * h * 3, 123), w, h);
      final o = resizeFrame(f);
      expect(o.width, 640);
      expect(o.rgb.every((v) => v == 123), isTrue, reason: '${w}x$h');
      expect(o.rgb.length, 640 * o.height * 3);
    }
  });
}
