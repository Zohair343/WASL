// End-to-end through the REAL worker isolate (original holistic_landmarker.task + exported classifier), on the
// desktop test host. A real photo of a person with both hands raised (fixture, 640x427) alternates with blank
// frames to emulate "raise hands -> sign -> lower hands". Frames are fed as BGRA (iOS-style) or as a
// sensor-rotated image with rotation=90 (Android-style) and must give the same top-3 glosses.
import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:wasl/engine/recognition/frame_convert.dart';
import 'package:wasl/engine/recognition/recognition_worker.dart';

const _w = 640, _h = 427;

Uint8List _bgra(Uint8List rgb, int w, int h) {
  final out = Uint8List(w * h * 4);
  for (var i = 0; i < w * h; i++) {
    out[i * 4] = rgb[i * 3 + 2];
    out[i * 4 + 1] = rgb[i * 3 + 1];
    out[i * 4 + 2] = rgb[i * 3];
    out[i * 4 + 3] = 255;
  }
  return out;
}

/// rotate counter-clockwise 90: what a sensor that is mounted 90 deg clockwise would deliver
Uint8List _rotCcw(Uint8List rgb, int w, int h) {
  final out = Uint8List(w * h * 3);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final ox = y, oy = w - 1 - x; // new width = h
      final o = (oy * h + ox) * 3, s = (y * w + x) * 3;
      out[o] = rgb[s];
      out[o + 1] = rgb[s + 1];
      out[o + 2] = rgb[s + 2];
    }
  }
  return out;
}

Future<List<FrameResult>> _run({required bool sensorRotated, int active = 24, int idle = 14}) async {
  final rgb = File('test/fixtures/pose_640x427.rgb').readAsBytesSync();
  final rp = ReceivePort();
  final iso = await Isolate.spawn(
    recognitionWorkerMain,
    WorkerInit(
      reply: rp.sendPort,
      task: TransferableTypedData.fromList([File('assets/recognition/holistic_landmarker.task').readAsBytesSync()]),
      weights: TransferableTypedData.fromList([File('assets/recognition/sign_model.f32').readAsBytesSync()]),
      manifestJson: File('assets/recognition/sign_model.json').readAsStringSync(),
      configJson: File('assets/recognition/config.json').readAsStringSync(),
    ),
  );
  final inbox = StreamIterator<dynamic>(rp);
  Future<dynamic> next() async => (await inbox.moveNext()) ? inbox.current : null;
  final ready = await next();
  expect(ready, isA<WorkerReady>(), reason: ready is WorkerError ? ready.message : '');
  final port = (ready as WorkerReady).port;
  // ignore: avoid_print
  print('worker ready in ${ready.loadMs} ms (model + landmarker + warm-up)');

  port.send(StartSession(1));
  expect(await next(), isA<SessionStarted>());
  final results = <FrameResult>[];
  final upright = _bgra(rgb, _w, _h);
  final rotated = _bgra(_rotCcw(rgb, _w, _h), _h, _w);
  final blankUp = Uint8List(_w * _h * 4), blankRot = Uint8List(_w * _h * 4);
  for (var i = 0; i < active + idle; i++) {
    final isActive = i < active;
    final data = sensorRotated ? (isActive ? rotated : blankRot) : (isActive ? upright : blankUp);
    final fw = sensorRotated ? _h : _w, fh = sensorRotated ? _w : _h;
    port.send(
      FrameMsg(
        session: 1,
        format: FramePixelFormat.bgra8888,
        width: fw,
        height: fh,
        planes: [FramePlaneMsg(TransferableTypedData.fromList([data]), fw * 4, 4)],
        rotation: sensorRotated ? 90 : 0,
        mirror: false,
      ),
    );
    dynamic m;
    do {
      m = await next();
      expect(m, isNot(isA<WorkerError>()), reason: m is WorkerError ? m.message : '');
    } while (m is! FrameResult);
    results.add(m);
  }
  port.send(StopSession(1));
  expect(await next(), isA<SessionStopped>());
  port.send(DisposeWorker());
  await Future<void>.delayed(const Duration(milliseconds: 500));
  iso.kill(priority: Isolate.immediate);
  await inbox.cancel();
  return results;
}

void main() {
  test('worker: real photo + blank frames -> one sign with top-3 glosses; rotation path gives the same result', () async {
    final a = await _run(sensorRotated: false);
    final signs = a.where((r) => r.outcomeKind == 0).toList(); // SegmentKind.sign
    expect(signs.length, 1, reason: 'exactly one finished sign expected, got ${a.map((r) => r.outcomeKind).toList()}');
    final top = signs.single.top3;
    expect(top.length, 3);
    // ignore: avoid_print
    print('upright  top3: ${top.map((g) => '${g[0]} ${(g[1] as double).toStringAsFixed(3)}').join(', ')}');

    final lm = (a.map((r) => r.landmarkUs).toList()..sort());
    // ignore: avoid_print
    print('desktop-host timings per frame: landmarks median ${lm[lm.length ~/ 2] / 1000} ms, '
        'convert median ${(a.map((r) => r.convertUs).toList()..sort())[a.length ~/ 2] / 1000} ms');

    final b = await _run(sensorRotated: true);
    final signsB = b.where((r) => r.outcomeKind == 0).toList();
    expect(signsB.length, 1);
    // ignore: avoid_print
    print('rotated  top3: ${signsB.single.top3.map((g) => '${g[0]} ${(g[1] as double).toStringAsFixed(3)}').join(', ')}');
    expect([for (final g in signsB.single.top3) g[0]], [for (final g in top) g[0]]);
    for (var i = 0; i < 3; i++) {
      expect(signsB.single.top3[i][1] as double, closeTo(top[i][1] as double, 2e-3));
    }
  }, timeout: const Timeout(Duration(minutes: 6)));

  test('pipeline: frames sent back-to-back are all acknowledged, results stay in order, stop leaves nothing pending', () async {
    final rgb = File('test/fixtures/pose_640x427.rgb').readAsBytesSync();
    final rp = ReceivePort();
    final iso = await Isolate.spawn(
      recognitionWorkerMain,
      WorkerInit(
        reply: rp.sendPort,
        task: TransferableTypedData.fromList([File('assets/recognition/holistic_landmarker.task').readAsBytesSync()]),
        weights: TransferableTypedData.fromList([File('assets/recognition/sign_model.f32').readAsBytesSync()]),
        manifestJson: File('assets/recognition/sign_model.json').readAsStringSync(),
        configJson: File('assets/recognition/config.json').readAsStringSync(),
      ),
    );
    final inbox = StreamIterator<dynamic>(rp);
    Future<dynamic> next() async => (await inbox.moveNext()) ? inbox.current : null;
    final port = ((await next()) as WorkerReady).port;
    port.send(StartSession(5));
    expect(await next(), isA<SessionStarted>());
    final frame = _bgra(rgb, _w, _h);
    const sent = 12;
    for (var i = 0; i < sent; i++) {
      port.send(FrameMsg(
        session: 5,
        format: FramePixelFormat.bgra8888,
        width: _w,
        height: _h,
        planes: [FramePlaneMsg(TransferableTypedData.fromList([frame]), _w * 4, 4)],
        rotation: 0,
        mirror: false,
      ));
    }
    var acks = 0, real = 0;
    var lastClock = -1.0;
    while (acks < sent) {
      final m = await next();
      expect(m, isNot(isA<WorkerError>()), reason: m is WorkerError ? m.message : '');
      if (m is FrameResult) {
        acks++;
        if (m.outcomeKind != -1) {
          real++;
          expect(m.clock, greaterThan(lastClock), reason: 'results must be in time order');
          lastClock = m.clock;
        }
      }
    }
    expect(real, greaterThan(0));
    expect(real, lessThanOrEqualTo(sent));
    // ignore: avoid_print
    print('pipeline: $sent frames sent at once -> $real processed, ${sent - real} replaced by newer ones, $acks acknowledged');
    // a frame sent right before Stop must still be acknowledged (and not processed)
    port.send(FrameMsg(
      session: 5,
      format: FramePixelFormat.bgra8888,
      width: _w,
      height: _h,
      planes: [FramePlaneMsg(TransferableTypedData.fromList([frame]), _w * 4, 4)],
      rotation: 0,
      mirror: false,
    ));
    port.send(StopSession(5));
    var gotAck = false, gotStopped = false;
    while (!(gotAck && gotStopped)) {
      final m = await next();
      if (m is FrameResult) gotAck = true;
      if (m is SessionStopped) gotStopped = true;
    }
    port.send(DisposeWorker());
    await Future<void>.delayed(const Duration(milliseconds: 500));
    iso.kill(priority: Isolate.immediate);
    await inbox.cancel();
  }, timeout: const Timeout(Duration(minutes: 6)));
}
