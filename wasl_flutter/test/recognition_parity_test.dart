// Parity of the Dart recognition port with the ORIGINAL Python code (golden data produced by
// FYP_Backend/mobile_export/make_golden.py from sign_pipeline.py, live_llm.py and the Keras model).
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:wasl/engine/recognition/features.dart';
import 'package:wasl/engine/recognition/sentence_session.dart';
import 'package:wasl/engine/recognition/sign_model.dart';
import 'package:wasl/engine/recognition/sign_segmenter.dart';

Float32List _dec(Map e) => Float32List.view(Uint8List.fromList(zlib.decode(base64.decode(e['z'] as String))).buffer);

List<Float32List> _frames(Map e) {
  final all = _dec(e);
  final t = (e['shape'] as List)[0] as int;
  return [for (var i = 0; i < t; i++) Float32List.fromList(all.sublist(i * rawDim, (i + 1) * rawDim))];
}

double _maxDiff(Float32List a, Float32List b) {
  expect(a.length, b.length);
  var m = 0.0;
  for (var i = 0; i < a.length; i++) {
    m = math.max(m, (a[i] - b[i]).abs());
  }
  return m;
}

void main() {
  final golden = jsonDecode(File('test/golden/recognition_golden.json').readAsStringSync()) as Map<String, dynamic>;
  final model = SignModel.fromAssets(
    File('assets/recognition/sign_model.f32').readAsBytesSync(),
    File('assets/recognition/sign_model.json').readAsStringSync(),
  );
  final cfg = jsonDecode(File('assets/recognition/config.json').readAsStringSync()) as Map<String, dynamic>;
  final glosses = (cfg['glosses'] as List).cast<String>();

  test('model: Dart forward pass == Keras on 24 random tensors', () {
    final m = golden['model'] as Map;
    final x = _dec(m['x'] as Map), p = _dec(m['p'] as Map);
    final n = ((m['x'] as Map)['shape'] as List)[0] as int;
    final per = model.seqLen * model.featureDim;
    var worst = 0.0;
    for (var i = 0; i < n; i++) {
      final got = model.predict(Float32List.fromList(x.sublist(i * per, (i + 1) * per)));
      final ref = Float32List.fromList(p.sublist(i * model.classes, (i + 1) * model.classes));
      worst = math.max(worst, _maxDiff(got, ref));
      expect(_argmax(got), _argmax(ref));
      expect(got.fold<double>(0, (a, b) => a + b), closeTo(1.0, 1e-5));
    }
    // ignore: avoid_print
    print('model max |dp| vs Keras = $worst');
    expect(worst, lessThan(1e-5));
  });

  group('features (sign_pipeline.make_sample)', () {
    final cases = (golden['cases'] as List).cast<Map<String, dynamic>>();
    var worstFeature = 0.0;
    tearDownAll(() => print('features: worst |dart - python| over ${cases.length} segments = $worstFeature')); // ignore: avoid_print
    for (var i = 0; i < cases.length; i++) {
      test('case $i', () {
        final c = cases[i];
        final aspect = (c['aspect'] as num).toDouble();
        final raw = _frames(c['raw'] as Map);
        // signing_activity per frame
        final act = signingActivity(raw, aspect, (cfg['rest_level'] as num).toDouble());
        expect(act, (c['activity'] as List).cast<bool>());
        // fill_hand_gaps
        final filled = fillHandGaps(raw);
        final ef = _frames(c['filled'] as Map);
        for (var t = 0; t < raw.length; t++) {
          expect(_maxDiff(filled[t], ef[t]), lessThan(1e-6), reason: 'filled frame $t');
        }
        // trim
        expect(trimToSigning(filled, aspect).length, c['trimmed_len']);
        // full feature vector
        final feat = makeSample(raw, aspect);
        final ef2 = _dec(c['features'] as Map);
        final d = _maxDiff(feat, ef2);
        worstFeature = math.max(worstFeature, d);
        expect(d, lessThan(2e-4), reason: 'feature max diff $d');
        // and the model on OUR features == Keras on the Python features
        final probs = _dec(c['probs'] as Map);
        final got = model.predict(feat);
        expect(_argmax(got), _argmax(probs));
        expect(_maxDiff(got, probs), lessThan(5e-3));
      });
    }
  });

  group('live logic replay (live_llm.py segmentation + slots + auto build)', () {
    final streams = (golden['streams'] as List).cast<Map<String, dynamic>>();
    for (var si = 0; si < streams.length; si++) {
      test('stream $si', () async {
        final s = streams[si];
        final frames = _frames(s['frames'] as Map);
        final nows = (s['nows'] as List).cast<num>().map((e) => e.toDouble()).toList();
        final aspect = (s['aspect'] as num).toDouble();
        final events = (s['events'] as List).cast<Map<String, dynamic>>();

        final seg = SignSegmenter(
          glosses: glosses,
          classify: model.predict,
          seqLen: model.seqLen,
          restLevel: (cfg['rest_level'] as num).toDouble(),
          maxSignSeconds: (cfg['max_sign_seconds'] as num).toDouble(),
          trimMode: cfg['trim_mode'] as String,
        );
        var frameNo = 0;
        final builds = <Map<String, dynamic>>[];
        final session = SentenceSession(
          build: (slots, abort) async {
            builds.add({
              'frame': frameNo,
              'slots': [
                for (final sl in slots) [for (final g in sl) [g.gloss, g.confidence]],
              ],
            });
            return SentenceResult(sentence: 'ok', fallback: false);
          },
          onSentence: (_) {},
        );
        final signs = <Map<String, dynamic>>[];
        for (var i = 0; i < frames.length; i++) {
          frameNo = i;
          final out = seg.process(frames[i], aspect, nows[i]);
          if (out != null) {
            signs.add({'frame': i, 'kind': out.kind, 'top3': [for (final g in out.top3) [g.gloss, g.confidence]], 'len': out.frames});
          }
          session.onFrame(outcome: out, signing: seg.signing, clock: (nows[i] * 1000.0) / 1000.0);
          await Future<void>.delayed(Duration.zero);
        }
        frameNo = frames.length;
        await session.finish();

        final expSigns = events.where((e) => e['type'] == 'sign' || e['type'] == 'short').toList();
        expect(signs.length, expSigns.length, reason: 'sign/short event count');
        for (var k = 0; k < signs.length; k++) {
          final a = signs[k], e = expSigns[k];
          expect(a['frame'], e['frame'], reason: 'event $k frame');
          expect(a['len'], e['seg_len'], reason: 'event $k segment length');
          if (e['type'] == 'short') {
            expect(a['kind'], SegmentKind.tooShort);
          } else {
            final at = (a['top3'] as List), et = (e['top3'] as List);
            expect([for (final g in at) g[0]], [for (final g in et) g[0]], reason: 'event $k glosses');
            for (var j = 0; j < 3; j++) {
              expect((at[j][1] as double), closeTo((et[j][1] as num).toDouble(), 5e-3), reason: 'event $k conf');
            }
          }
        }
        final expBuilds = events.where((e) => e['type'] == 'build').toList();
        expect(builds.length, expBuilds.length, reason: 'number of LLM requests');
        for (var k = 0; k < builds.length; k++) {
          final a = builds[k], e = expBuilds[k];
          expect(a['frame'], e['frame'], reason: 'build $k triggered at frame');
          final as_ = a['slots'] as List, es = e['slots'] as List;
          expect(as_.length, es.length, reason: 'build $k slot count');
          for (var q = 0; q < as_.length; q++) {
            expect([for (final g in as_[q] as List) g[0]], [for (final g in es[q] as List) g[0]], reason: 'build $k slot $q');
          }
        }
        // ignore: avoid_print
        print('stream $si: ${signs.length} sign events, ${builds.length} LLM requests - identical to Python');
      });
    }
  });
}

int _argmax(Float32List v) {
  var b = 0;
  for (var i = 1; i < v.length; i++) {
    if (v[i] > v[b]) b = i;
  }
  return b;
}
