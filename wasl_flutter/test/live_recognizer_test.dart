// Result delivery + failure reporting of LiveRecognizer (the real worker isolate, a fake HTTP server, no camera).
// Regression tests for: a sentence that arrives AFTER Stop / the 10 s cut-off was being discarded; failures were silent.
import 'dart:async';
import 'dart:convert';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:wasl/engine/recognition/live_recognizer.dart';
import 'package:wasl/engine/recognition/recognition_worker.dart';
import 'package:wasl/engine/recognition/sentence_client.dart';

const _cam = CameraDescription(name: '0', lensDirection: CameraLensDirection.front, sensorOrientation: 270);

FrameResult _frame(LiveRecognizer r, {bool sign = false, double clock = 1.0}) => FrameResult(
  session: r.currentSession,
  clock: clock,
  signing: false,
  convertUs: 1,
  landmarkUs: 1,
  logicUs: 1,
  outcomeKind: sign ? 0 : null,
  top3: sign
      ? [
          ['I', 0.7],
          ['you', 0.2],
          ['yes', 0.1],
        ]
      : const [],
  segmentFrames: 20,
  poseSeen: true,
  handsSeen: 2,
);

LiveRecognizer _make({required Duration delay, bool fallback = false, int status = 200}) => LiveRecognizer(
  client: SentenceClient(
    endpoint: 'https://llm.test',
    client: MockClient((req) async {
      await Future<void>.delayed(delay);
      return http.Response(jsonEncode({'sentence': 'I am hungry.', 'fallback': fallback, 'chosen': ['I']}), status, headers: {'content-type': 'application/json'});
    }),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // The recogniser needs the Android/iOS platform check to pass; emulate Android.
  setUpAll(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);
  tearDownAll(() => debugDefaultTargetPlatformOverride = null);

  test('Stop: a sentence still being generated is delivered (not discarded)', () async {
    final r = _make(delay: const Duration(milliseconds: 400));
    addTearDown(r.dispose);
    final shown = <String>[];
    final problems = <RecognitionProblem>[];
    expect(await r.beginForTest(description: _cam, onText: shown.add, onProblem: problems.add), isTrue);
    r.feedForTest(_frame(r, sign: true));
    final result = await r.finish(); // builds the queued sign ("end") and WAITS for the answer
    expect(result?.text, 'I am hungry.');
    expect(shown, ['I am hungry.']);
    expect(problems, isEmpty);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('answer that arrives after Stop while a pause-triggered request is in flight is delivered', () async {
    final r = _make(delay: const Duration(milliseconds: 500));
    addTearDown(r.dispose);
    final shown = <String>[];
    expect(await r.beginForTest(description: _cam, onText: shown.add), isTrue);
    r.feedForTest(_frame(r, sign: true, clock: 1.0));
    r.feedForTest(_frame(r, clock: 4.2)); // 3 s pause -> request goes out
    final result = await r.finish(); // Stop while the request is still running
    expect(result?.text, 'I am hungry.');
    expect(shown, ['I am hungry.']);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('cancel(): the late answer is discarded', () async {
    final r = _make(delay: const Duration(milliseconds: 300));
    addTearDown(r.dispose);
    final shown = <String>[];
    expect(await r.beginForTest(description: _cam, onText: shown.add), isTrue);
    r.feedForTest(_frame(r, sign: true, clock: 1.0));
    r.feedForTest(_frame(r, clock: 4.2));
    r.cancel();
    await Future<void>.delayed(const Duration(milliseconds: 800));
    expect(shown, isEmpty);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('LLM not used (fallback) is reported, no text shown', () async {
    final r = _make(delay: Duration.zero, fallback: true);
    addTearDown(r.dispose);
    final shown = <String>[];
    final problems = <RecognitionProblem>[];
    expect(await r.beginForTest(description: _cam, onText: shown.add, onProblem: problems.add), isTrue);
    r.feedForTest(_frame(r, sign: true));
    expect(await r.finish(), isNull);
    expect(shown, isEmpty);
    expect(problems, [RecognitionProblem.sentenceFailed]);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('server error is reported', () async {
    final r = _make(delay: Duration.zero, status: 500);
    addTearDown(r.dispose);
    final problems = <RecognitionProblem>[];
    expect(await r.beginForTest(description: _cam, onText: (_) {}, onProblem: problems.add), isTrue);
    r.feedForTest(_frame(r, sign: true));
    expect(await r.finish(), isNull);
    expect(problems, [RecognitionProblem.sentenceFailed]);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('no frames from the camera is reported on Stop', () async {
    final r = _make(delay: Duration.zero);
    addTearDown(r.dispose);
    final problems = <RecognitionProblem>[];
    expect(await r.beginForTest(description: _cam, onText: (_) {}, onProblem: problems.add), isTrue);
    expect(await r.finish(), isNull);
    expect(problems, [RecognitionProblem.noVideo]);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('debug summary reports fps, detection rates and timings', () async {
    final r = _make(delay: Duration.zero);
    addTearDown(r.dispose);
    expect(await r.beginForTest(description: _cam, onText: (_) {}), isTrue);
    for (var i = 0; i < 21; i++) {
      r.feedForTest(FrameResult(
        session: r.currentSession,
        clock: 1.0 + i * 0.1, // 10 fps
        signing: false,
        convertUs: 4000,
        landmarkUs: 90000,
        logicUs: 1,
        poseSeen: true,
        handsSeen: i.isEven ? 2 : 0,
      ));
    }
    final t = r.debugSummary();
    expect(t, contains('10.0 fps'));
    expect(t, contains('hands 52%'));
    expect(t, contains('both 52%'));
    expect(t, contains('mp 90 ms'));
    await r.finish();
  }, timeout: const Timeout(Duration(minutes: 3)));
}
