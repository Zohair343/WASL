// Timeline compiler: turns a sequence of sign definitions into time-stamped
// keyframe tracks for the dominant hand (R), non-dominant hand (L) and face,
// plus sentence-level non-manual overlays. Pure data, no rendering.
import 'dart:math' as math;

typedef SignDef = Map<String, dynamic>;
typedef Spec = Map<String, dynamic>;

final Spec restSpec = Map.unmodifiable({'hs': 'relaxed', 'loc': 'rest', 'palm': 'in', 'fing': 'down-fwd', 'contact': 'wrist'});

class Timing {
  const Timing({
    this.restIn = 0.45,
    this.restOut = 0.6,
    this.transition = 0.26,
    this.letterTransition = 0.16,
    this.hold = 0.12,
    this.letterHold = 0.18,
    this.gapMissing = 0.35,
  });
  final double restIn, restOut, transition, letterTransition, hold, letterHold, gapMissing;
}

/// One playable item: a resolved sign / letter / missing token.
class PlayItem {
  PlayItem({required this.kind, this.def, required this.label, this.token, this.group});
  final String kind; // 'sign' | 'letter' | 'missing' | 'gesture'
  final SignDef? def;
  final String label;
  final int? token;
  final String? group;
}

class NmmRange {
  const NmmRange(this.type, this.from, this.to);
  final String type;
  final int from, to;
}

class Key {
  Key(this.t, this.v, this.ease);
  final double t;
  final Spec v;
  final String ease;
}

class Segment {
  Segment({required this.index, required this.label, required this.kind, this.id, required this.start, required this.end});
  final int index;
  final String label, kind;
  final String? id;
  final double start, end;
}

class Overlay {
  Overlay(this.type, this.start, this.end);
  final String type;
  final double start, end;
}

class Timeline {
  Timeline(this.duration, this.tracks, this.segments, this.overlays);
  final double duration;
  final Map<String, List<Key>> tracks;
  final List<Segment> segments;
  final List<Overlay> overlays;
}

final Spec _faceDefault = {
  'brows': 0,
  'mouth': 'neutral',
  'head': [0, 0, 0],
};

Spec _merge(Spec prev, Spec? next) {
  if (next == null) return prev;
  return {...prev, ...next, 'ease': next['ease']};
}

Timeline compileTimeline(List<PlayItem> items, {List<NmmRange> nmm = const [], Timing timing = const Timing()}) {
  final T = timing;
  final tracks = <String, List<Key>>{'R': [], 'L': [], 'face': []};
  final segments = <Segment>[];
  var t = 0.0;
  void push(String track, double time, Spec value, [String ease = 'inout']) => tracks[track]!.add(Key(time, value, ease));

  push('R', 0, restSpec);
  push('L', 0, restSpec);
  push('face', 0, _faceDefault);
  String? prevKind;
  Spec lastL = restSpec;
  var started = false;

  for (var index = 0; index < items.length; index++) {
    final item = items[index];
    if (item.kind == 'missing' || item.def == null) {
      final start = t;
      t += T.gapMissing;
      segments.add(Segment(index: index, label: item.label, kind: 'missing', start: start, end: t));
      continue;
    }
    final def = item.def!;
    final isLetter = item.kind == 'letter';
    final transition = !started ? T.restIn : (isLetter && prevKind == 'letter' ? T.letterTransition : T.transition);
    final keys = (def['keys'] as List).cast<Map<String, dynamic>>();
    final twoHanded = keys.any((k) => k['L'] != null);
    final base = (def['base'] as Map?)?.cast<String, dynamic>() ?? const {};
    Spec R = {...restSpec, ...((base['R'] as Map?)?.cast<String, dynamic>() ?? const {})};
    Spec L = {...restSpec, ...((base['L'] as Map?)?.cast<String, dynamic>() ?? const {})};
    Spec face = {..._faceDefault, ...((base['face'] as Map?)?.cast<String, dynamic>() ?? const {})};
    final start = t;
    if (!twoHanded && !identical(lastL, restSpec)) push('L', t + transition, restSpec);
    for (var ki = 0; ki < keys.length; ki++) {
      final k = keys[ki];
      t += ki == 0 ? transition : ((k['d'] ?? 250) as num) / 1000;
      final kR = (k['R'] as Map?)?.cast<String, dynamic>();
      final kL = (k['L'] as Map?)?.cast<String, dynamic>();
      R = kR != null ? _merge(R, kR) : {...R, 'ease': k['ease']};
      push('R', t, R, (kR?['ease'] as String?) ?? (k['ease'] as String?) ?? 'inout');
      if (twoHanded) {
        L = kL != null ? _merge(L, kL) : {...L, 'ease': k['ease']};
        push('L', t, L, (kL?['ease'] as String?) ?? (k['ease'] as String?) ?? 'inout');
      }
      final kFace = (k['face'] as Map?)?.cast<String, dynamic>();
      if (kFace != null || ki == 0) {
        face = {...face, ...?kFace};
        push('face', t, face);
      }
      final hold = k['hold'];
      if (hold != null && hold != 0) {
        t += (hold as num) / 1000;
        push('R', t, R, 'linear');
        if (twoHanded) push('L', t, L, 'linear');
      }
    }
    final signStart = start + transition * 0.5;
    t += isLetter ? T.letterHold : T.hold;
    push('R', t, R, 'linear');
    if (twoHanded) push('L', t, L, 'linear');
    segments.add(Segment(index: index, label: item.label, kind: item.kind, id: def['id'] as String?, start: signStart, end: t));
    lastL = twoHanded ? L : restSpec;
    prevKind = item.kind;
    started = true;
  }

  if (started) {
    t += T.restOut;
    push('R', t, restSpec);
    push('L', t, restSpec);
    push('face', t, _faceDefault);
  }
  final duration = math.max(t, 0.001);

  final overlays = <Overlay>[];
  for (final n in nmm) {
    final segs = segments.where((s) => s.index >= n.from && s.index <= n.to).toList();
    if (segs.isEmpty) continue;
    overlays.add(Overlay(n.type, math.max(0.0, segs.first.start - 0.15), segs.last.end + 0.1));
  }
  for (final k in tracks.keys) {
    // stable sort by time
    final list = tracks[k]!;
    final indexed = list.asMap().entries.toList()
      ..sort((a, b) {
        final c = a.value.t.compareTo(b.value.t);
        return c != 0 ? c : a.key.compareTo(b.key);
      });
    tracks[k] = indexed.map((e) => e.value).toList();
  }
  return Timeline(duration, tracks, segments, overlays);
}

double easeCurve(String? kind, double u) {
  switch (kind) {
    case 'linear':
      return u;
    case 'in':
      return u * u * u;
    case 'out':
      return 1 - math.pow(1 - u, 3).toDouble();
    case 'snap':
      return u < 0.5 ? 4 * u * u * u : 1 - math.pow(-2 * u + 2, 3).toDouble() / 2;
    default:
      return u * u * (3 - 2 * u);
  }
}

/// Find the key index i such that track[i].t <= t < track[i+1].t.
int findKey(List<Key> track, double t) {
  if (t <= track.first.t) return 0;
  var lo = 0, hi = track.length - 1;
  if (t >= track[hi].t) return hi;
  while (hi - lo > 1) {
    final mid = (lo + hi) >> 1;
    if (track[mid].t <= t) {
      lo = mid;
    } else {
      hi = mid;
    }
  }
  return lo;
}

class OverlayWeights {
  double yn = 0, wh = 0, neg = 0, negPhase = 0, cond = 0;
}

OverlayWeights overlayAt(List<Overlay> overlays, double t) {
  final out = OverlayWeights();
  for (final o in overlays) {
    if (t < o.start || t > o.end) continue;
    const ramp = 0.2;
    final w = math.min(1.0, math.min((t - o.start) / ramp, (o.end - t) / ramp));
    if (o.type == 'yn-question') {
      out.yn = math.max(out.yn, w);
    } else if (o.type == 'wh-question') {
      out.wh = math.max(out.wh, w);
    } else if (o.type == 'negation') {
      out.neg = math.max(out.neg, w);
      out.negPhase = t - o.start;
    } else if (o.type == 'conditional') {
      out.cond = math.max(out.cond, w);
    }
  }
  return out;
}

int segmentAt(List<Segment> segments, double t) {
  for (var i = 0; i < segments.length; i++) {
    if (t >= segments[i].start && t < segments[i].end) return i;
  }
  return -1;
}
