// The Dart/MediaPipe landmark extraction (original holistic_landmarker.task, package mediapipe_vision, MediaPipe 1.2.3)
// must give the same raw landmark vector as FYP_Backend's Python HolisticExtractor on identical pixels.
// Fixture: a real photo (640x427 RGB) and the vector Python's landmarks_to_raw() produced for it.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mediapipe_vision/mediapipe_vision.dart';
import 'package:wasl/engine/recognition/recognition_worker.dart' show landmarksToRaw;

void main() {
  test('landmarksToRaw(Dart MediaPipe) == Python landmarks_to_raw on the same pixels', () async {
    final rgb = File('test/fixtures/pose_640x427.rgb').readAsBytesSync();
    final py = jsonDecode(File('test/fixtures/pose_640x427_python_raw.json').readAsStringSync()) as Map<String, dynamic>;
    final expected = (py['raw'] as List).cast<num>();
    final task = await HolisticLandmarker.create(
      HolisticLandmarkerOptions(
        modelPath: 'assets/recognition/holistic_landmarker.task',
        runningMode: RunningMode.video,
        minPoseDetectionConfidence: 0.5,
        minHandLandmarksConfidence: 0.5,
      ),
    );
    final r = await task.detectForVideo(
      VisionImage.fromPixels(pixels: Uint8List.fromList(rgb), width: py['w'] as int, height: py['h'] as int, format: VisionPixelFormat.rgb),
      timestampMilliseconds: 0,
    );
    await task.dispose();
    final raw = landmarksToRaw(r);
    var worst = 0.0;
    var nonzero = 0;
    for (var i = 0; i < 258; i++) {
      // face block (258..320) is intentionally left zero in Dart: the model does not use it
      final d = (raw[i] - expected[i]).abs();
      if (d > worst) worst = d;
      if (raw[i] != 0) nonzero++;
    }
    // ignore: avoid_print
    print('landmark vector max |dart - python| = $worst over 258 values ($nonzero non-zero)');
    expect(nonzero, greaterThan(150), reason: 'pose and both hands must be detected in the fixture');
    expect(worst, lessThan(1e-6));
  }, timeout: const Timeout(Duration(minutes: 5)));
}
