// Dart port of the feature pipeline in FYP_Backend/sign_pipeline.py (section 4, "FEATURE ENGINEERING"):
// signing_activity, fill_hand_gaps, trim_to_signing, resample, raw_to_features, make_sample.
// Semantics are copied 1:1 (including NumPy's round-half-to-even and float32 storage); nothing here is
// tuned. Verified against the Python functions by test/recognition_parity_test.dart.
import 'dart:math' as math;
import 'dart:typed_data';

// Raw per-frame layout (sign_pipeline.py "RAW KEYPOINT LAYOUT").
const int rawDim = 321;
const int poseStart = 0, poseEnd = 132; // 33 x (x, y, z, visibility)
const int lhStart = 132, lhEnd = 195; // 21 x (x, y, z)
const int rhStart = 195, rhEnd = 258; // 21 x (x, y, z)
const int faceStart = 258, faceEnd = 321; // not used by the model (use_face = false)
const int upperBody = 25; // pose points 0..24
const double restLevelDefault = 1.25;

/// Python `round()` / `np.round`: round half to even.
int roundHalfEven(double v) {
  final f = v.floorToDouble();
  final d = v - f;
  if (d < 0.5) return f.toInt();
  if (d > 0.5) return f.toInt() + 1;
  return f.toInt().isEven ? f.toInt() : f.toInt() + 1;
}

bool _poseOk(Float32List raw) {
  var s = 0.0;
  for (var i = poseStart; i < poseEnd; i++) {
    s += raw[i].abs();
  }
  return s > 0;
}

bool _handOk(Float32List raw, int start) {
  var s = 0.0;
  for (var i = start; i < start + 63; i++) {
    s += raw[i].abs();
  }
  return s > 0;
}

/// hands_present(): any hand detected in this frame.
bool handsPresentFrame(Float32List raw) => _handOk(raw, lhStart) || _handOk(raw, rhStart);

/// signing_activity() for ONE frame: true when a detected hand is raised above the resting position.
bool signingActivityFrame(Float32List raw, double aspect, [double restLevel = restLevelDefault]) {
  final poseOk = _poseOk(raw);
  // pose point 11 / 12 = shoulders; each point is (x, y, z, visibility)
  final lx = raw[11 * 4], ly = raw[11 * 4 + 1], rx = raw[12 * 4], ry = raw[12 * 4 + 1];
  final shY = (ly + ry) / 2;
  final dx = (lx - rx) * aspect, dy = (ly - ry);
  final sw = math.sqrt(dx * dx + dy * dy);
  final limit = shY + restLevel * math.max(sw, 1e-3);
  var active = false;
  for (final start in const [lhStart, rhStart]) {
    if (!_handOk(raw, start)) continue;
    final raised = raw[start + 1] < limit; // wrist y (y grows downwards)
    if (poseOk ? raised : true) active = true;
  }
  return active;
}

List<bool> signingActivity(List<Float32List> raw, double aspect, [double restLevel = restLevelDefault]) =>
    [for (final f in raw) signingActivityFrame(f, aspect, restLevel)];

/// fill_hand_gaps(): short gaps (<= maxGap frames) BETWEEN two detections are linearly interpolated.
List<Float32List> fillHandGaps(List<Float32List> raw, {int maxGap = 6}) {
  List<Float32List>? out;
  for (final start in const [lhStart, rhStart]) {
    final idx = <int>[];
    for (var t = 0; t < raw.length; t++) {
      if (_handOk(raw[t], start)) idx.add(t);
    }
    if (idx.length < 2) continue;
    for (var g = 0; g < idx.length - 1; g++) {
      final a = idx[g], b = idx[g + 1];
      if (b - a <= 1) continue;
      if (b - a - 1 > maxGap) continue;
      out ??= [for (final f in raw) f]; // copy-on-write per frame below
      for (var t = a + 1; t < b; t++) {
        final w = (t - a) / (b - a);
        final nf = Float32List.fromList(out[t]);
        for (var k = 0; k < 63; k++) {
          nf[start + k] = (1 - w) * raw[a][start + k] + w * raw[b][start + k];
        }
        out[t] = nf;
      }
    }
  }
  return out ?? raw;
}

/// trim_to_signing(mode="activity", margin=2): drop idle frames at the start and end.
List<Float32List> trimToSigning(List<Float32List> raw, double aspect, {String mode = 'activity', int margin = 2}) {
  var idx = <int>[];
  if (mode == 'activity') {
    for (var t = 0; t < raw.length; t++) {
      if (signingActivityFrame(raw[t], aspect)) idx.add(t);
    }
  }
  if (idx.length < 3) {
    idx = [
      for (var t = 0; t < raw.length; t++)
        if (handsPresentFrame(raw[t])) t,
    ];
  }
  if (idx.isEmpty) return raw;
  final lo = math.max(idx.first - margin, 0);
  final hi = math.min(idx.last + margin + 1, raw.length);
  return raw.sublist(lo, hi);
}

/// resample(): np.linspace(0, T-1, n).round().astype(int) indexing.
List<Float32List> resample(List<Float32List> raw, int n) {
  final last = raw.length - 1;
  final step = last / (n - 1);
  final out = <Float32List>[];
  for (var k = 0; k < n; k++) {
    final pos = k == n - 1 ? last.toDouble() : k * step;
    out.add(raw[roundHalfEven(pos)]);
  }
  return out;
}

int featureDim({bool useFace = false}) {
  if (useFace) throw UnsupportedError('use_face=true is not used by the shipped model');
  return upperBody * 2 + 2 * (1 + 42 + 63); // 262
}

double _median(List<double> v) {
  final s = [...v]..sort();
  final m = s.length ~/ 2;
  return s.length.isOdd ? s[m] : (s[m - 1] + s[m]) / 2;
}

/// raw_to_features() (use_face = false). [raw] has exactly seq_len frames; returns seq_len x 262, row-major.
Float32List rawToFeatures(List<Float32List> raw, double aspect) {
  final T = raw.length;
  final dim = featureDim();
  final cx = List<double>.filled(T, 0), cy = List<double>.filled(T, 0), scale = List<double>.filled(T, 0);
  final poseOk = List<bool>.filled(T, false);
  final valid = List<bool>.filled(T, false);
  for (var t = 0; t < T; t++) {
    final f = raw[t];
    poseOk[t] = _poseOk(f);
    final lx = f[44] * aspect, ly = f[45], rx = f[48] * aspect, ry = f[49];
    cx[t] = (lx + rx) / 2;
    cy[t] = (ly + ry) / 2;
    final dx = lx - rx, dy = ly - ry;
    scale[t] = math.sqrt(dx * dx + dy * dy);
    valid[t] = poseOk[t] && scale[t] > 1e-3;
  }
  if (valid.contains(true)) {
    var mx = 0.0, my = 0.0, n = 0;
    final sc = <double>[];
    for (var t = 0; t < T; t++) {
      if (valid[t]) {
        mx += cx[t];
        my += cy[t];
        n++;
        sc.add(scale[t]);
      }
    }
    mx /= n;
    my /= n;
    final med = _median(sc);
    for (var t = 0; t < T; t++) {
      if (!valid[t]) {
        cx[t] = mx;
        cy[t] = my;
        scale[t] = med;
      }
    }
  } else {
    for (var t = 0; t < T; t++) {
      cx[t] = 0.5 * aspect;
      cy[t] = 0.5;
      scale[t] = 0.3;
    }
  }

  final out = Float32List(T * dim);
  for (var t = 0; t < T; t++) {
    final f = raw[t];
    var o = t * dim;
    final c0 = cx[t], c1 = cy[t], s = scale[t];
    // pose: upper-body x,y (x scaled by aspect), centred on shoulders, scaled by shoulder width
    for (var i = 0; i < upperBody; i++) {
      if (poseOk[t]) {
        out[o++] = ((f[i * 4] * aspect - c0) / s);
        out[o++] = ((f[i * 4 + 1] - c1) / s);
      } else {
        out[o++] = 0;
        out[o++] = 0;
      }
    }
    for (final start in const [lhStart, rhStart]) {
      final ok = _handOk(f, start);
      // hand copy with x, z scaled by aspect
      final h = List<double>.generate(63, (k) => k % 3 == 1 ? f[start + k].toDouble() : f[start + k] * aspect);
      out[o++] = ok ? 1 : 0;
      for (var i = 0; i < 21; i++) {
        if (ok) {
          out[o++] = (h[i * 3] - c0) / s;
          out[o++] = (h[i * 3 + 1] - c1) / s;
        } else {
          out[o++] = 0;
          out[o++] = 0;
        }
      }
      final ddx = h[9 * 3] - h[0], ddy = h[9 * 3 + 1] - h[1];
      final size = math.max(math.sqrt(ddx * ddx + ddy * ddy), 1e-4);
      for (var k = 0; k < 63; k++) {
        out[o++] = ok ? (h[k] - h[k % 3]) / size : 0;
      }
    }
    assert(o == (t + 1) * dim);
  }
  for (var i = 0; i < out.length; i++) {
    final v = out[i];
    out[i] = v < -10 ? -10 : (v > 10 ? 10 : v);
  }
  return out;
}

/// make_sample(): fill gaps -> trim to the signing part -> resample to [seqLen] -> features.
Float32List makeSample(List<Float32List> raw, double aspect, {int seqLen = 30, String trimMode = 'activity'}) {
  final r = trimToSigning(fillHandGaps(raw), aspect, mode: trimMode);
  return rawToFeatures(resample(r, seqLen), aspect);
}
