// Sign start/end detection + classification. Port of the per-frame loop in FYP_Backend/live_llm.py
// (lines 120-172), which is the same start/end logic as sign_pipeline.py live mode:
//   * a sign starts after 2 consecutive "hands raised" frames (the 3 frames before, incl. this one, are kept)
//   * it ends after `end_delay` seconds (>= 2 frames) with hands lowered, or when it exceeds 1.5 x the 95th
//     percentile sign length seen in training
//   * segments shorter than `min_sign` seconds are ignored; others are classified; the top-3 glosses with
//     their confidences are reported
// The caller supplies a monotonic clock `now` (seconds) so behaviour is deterministic and testable.
import 'dart:collection';
import 'dart:typed_data';

import 'features.dart';

class GlossScore {
  const GlossScore(this.gloss, this.confidence);
  final String gloss;
  final double confidence; // internal only - never shown in the UI
  @override
  String toString() => '$gloss ${confidence.toStringAsFixed(2)}';
}

enum SegmentKind { sign, tooShort }

class SegmentOutcome {
  SegmentOutcome.sign(this.top3, this.frames) : kind = SegmentKind.sign;
  SegmentOutcome.tooShort(this.frames) : kind = SegmentKind.tooShort, top3 = const [];
  final SegmentKind kind;
  final List<GlossScore> top3;
  final int frames;
}

typedef Classifier = Float32List Function(Float32List features);

class SignSegmenter {
  SignSegmenter({
    required this.glosses,
    required this.classify,
    required this.seqLen,
    required this.restLevel,
    required double maxSignSeconds,
    this.trimMode = 'activity',
    this.endDelay = 0.25,
    this.minSign = 0.3,
    double initialFps = 15.0,
    double startTime = 0.0,
  }) : maxSecs = maxSignSeconds * 1.5,
       _procFps = initialFps,
       _lastT = startTime;

  final List<String> glosses;
  final Classifier classify;
  final int seqLen;
  final double restLevel, endDelay, minSign, maxSecs;
  final String trimMode;

  double _procFps, _lastT;
  final Queue<Float32List> _pre = Queue();
  List<Float32List> _segment = [];
  bool signing = false;
  int _activeRun = 0, _idleRun = 0;

  /// Smoothed processing rate (frames/s), as `proc_fps` in live_llm.py.
  double get fps => _procFps;

  void _pushPre(Float32List raw) {
    _pre.addLast(raw);
    while (_pre.length > 3) {
      _pre.removeFirst();
    }
  }

  /// Feed one processed frame. [now] is a monotonic clock in seconds. Returns an outcome when a segment ended.
  SegmentOutcome? process(Float32List raw, double aspect, double now) {
    final dt = now - _lastT;
    _lastT = now;
    if (dt > 0) _procFps = 0.9 * _procFps + 0.1 / dt;
    final fpsNow = _procFps;

    final active = signingActivityFrame(raw, aspect, restLevel);
    final endFrames = _max(2, roundHalfEven(endDelay * fpsNow));
    var finish = false;
    if (!signing) {
      _pushPre(raw);
      _activeRun = active ? _activeRun + 1 : 0;
      if (_activeRun >= 2) {
        signing = true;
        _segment = _pre.toList();
        _idleRun = 0;
      }
    } else {
      _segment.add(raw);
      _idleRun = active ? 0 : _idleRun + 1;
      if (_idleRun >= endFrames || _segment.length > maxSecs * fpsNow) finish = true;
    }
    if (!finish) return null;

    final seg = _idleRun < _segment.length ? _segment.sublist(0, _segment.length - _idleRun) : _segment;
    signing = false;
    _activeRun = 0;
    _segment = [];
    _pre.clear();
    if (seg.length / fpsNow < minSign) return SegmentOutcome.tooShort(seg.length);
    final probs = classify(makeSample(seg, aspect, seqLen: seqLen, trimMode: trimMode));
    final order = List<int>.generate(probs.length, (i) => i)..sort((a, b) => probs[b].compareTo(probs[a]));
    return SegmentOutcome.sign([for (final k in order.take(3)) GlossScore(glosses[k], probs[k].toDouble())], seg.length);
  }

  /// Drops any partially captured sign (live_llm.py also drops it when the video ends).
  void reset() {
    signing = false;
    _activeRun = 0;
    _idleRun = 0;
    _segment = [];
    _pre.clear();
  }
}

int _max(int a, int b) => a > b ? a : b;
