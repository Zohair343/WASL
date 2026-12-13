// When recognised signs are sent to the LLM, and what happens to the answer. Port of the slot / `build_now`
// logic in FYP_Backend/live_llm.py (lines 93-118, 165-178):
//   * every accepted sign (top-1 confidence >= min_conf) becomes one "slot" holding its top-3 candidates
//   * only the newest `max_signs` slots are kept
//   * `auto_after` seconds after the last sign (hands down, no sign in progress) the pending slots are built
//   * only one build runs at a time; the sentence REPLACES the previous one; the built slots are consumed
//     (signs made while the LLM was answering stay queued)
// Additions needed on a phone (they do not change what is sent): one SentenceSession belongs to exactly one
// capture session - after [cancel] (stop/blur/new session) nothing it started can update the UI or start
// another request, and an in-flight request is aborted.
import 'dart:async';

import 'sign_segmenter.dart';

class SentenceResult {
  SentenceResult({required this.sentence, required this.fallback, this.chosen = const []});
  final String sentence;

  /// true = the LLM was not used (top-1 glosses only). Never shown as a translation.
  final bool fallback;
  final List<String> chosen;
}

/// Sends the slots to the LLM service. Returns null on any failure (network, HTTP, malformed answer).
typedef SentenceBuilder = Future<SentenceResult?> Function(List<List<GlossScore>> slots, Future<void> abort);

class SentenceSession {
  SentenceSession({
    required this.build,
    required this.onSentence,
    this.onFailure,
    this.minConf = 0.20,
    this.maxSigns = 8,
    this.autoAfter = 3.0,
  });

  final SentenceBuilder build;
  final void Function(String sentence) onSentence;
  final void Function(Object error)? onFailure;
  final double minConf, autoAfter;
  final int maxSigns;

  final List<List<GlossScore>> slots = [];
  double? _lastSignT;
  bool busy = false;
  bool _cancelled = false;
  Future<void>? _pending;
  final Completer<void> _abort = Completer<void>();

  bool get cancelled => _cancelled;

  /// Call once per processed frame, AFTER the segmenter handled it (same order as live_llm.py).
  void onFrame({SegmentOutcome? outcome, required bool signing, required double clock}) {
    if (_cancelled) return;
    if (outcome != null && outcome.kind == SegmentKind.sign && outcome.top3.isNotEmpty && outcome.top3.first.confidence >= minConf) {
      slots.add(outcome.top3);
      if (slots.length > maxSigns) slots.removeRange(0, slots.length - maxSigns);
      _lastSignT = clock;
    }
    if (autoAfter > 0 && slots.isNotEmpty && !signing && _lastSignT != null && clock - _lastSignT! >= autoAfter) {
      _lastSignT = null;
      _buildNow();
    }
  }

  void _buildNow() {
    if (_cancelled || busy || slots.isEmpty) return;
    final todo = [for (final s in slots) List<GlossScore>.of(s)];
    busy = true;
    _pending = () async {
      SentenceResult? r;
      try {
        r = await build(todo, _abort.future);
      } catch (e) {
        r = null;
        if (!_cancelled) onFailure?.call(e);
      }
      if (_cancelled) return; // stale: session stopped or superseded
      busy = false;
      final n = todo.length < slots.length ? todo.length : slots.length;
      slots.removeRange(0, n); // keep signs made while the LLM was answering
      if (r == null) {
        onFailure?.call('no sentence');
      } else if (r.fallback || r.sentence.trim().isEmpty) {
        onFailure?.call('llm unavailable');
      } else {
        onSentence(r.sentence.trim());
      }
    }();
  }

  /// End of the capture: wait for a running request, then build whatever is still queued ("end" in live_llm.py).
  Future<void> finish() async {
    if (_cancelled) return;
    await _pending;
    if (_cancelled) return;
    if (slots.isNotEmpty && !busy) {
      _buildNow();
      await _pending;
    }
  }

  /// Discard everything: no further callbacks, in-flight request aborted.
  void cancel() {
    _cancelled = true;
    slots.clear();
    if (!_abort.isCompleted) _abort.complete();
  }
}
