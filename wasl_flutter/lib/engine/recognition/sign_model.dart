// On-device inference for FYP_Backend/models/sign_model.keras, using the weights exported (unchanged,
// full float32) by FYP_Backend/mobile_export/export_for_mobile.py.
//
//   Dense(256) -> LayerNorm(eps 1e-3) -> ReLU -> BiGRU(128, sequences) -> BiGRU(96, last state)
//   -> Dense(128, relu) -> Dense(48, softmax)         (Dropout layers are inactive at inference)
//
// GRU = Keras GRU with reset_after=True, gate order z, r, h, sigmoid / tanh. The model is tiny (0.6 M
// parameters, ~20 M multiply-adds per sign) and is run once per finished sign, so a plain Dart
// implementation is fast enough and has no native-runtime/ABI risk. Numerics are checked against Keras
// and the ONNX export by test/recognition_parity_test.dart (max |dp| ~1e-7).
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

class SignModel {
  SignModel._(this._w, this.seqLen, this.featureDim, this.classes);

  /// [weights] = sign_model.f32 bytes, [manifestJson] = sign_model.json text.
  factory SignModel.fromAssets(Uint8List weights, String manifestJson) {
    final m = jsonDecode(manifestJson) as Map<String, dynamic>;
    if (m['format'] != 'wasl-gru-v1' || m['dtype'] != 'float32') {
      throw FormatException('Unsupported model format ${m['format']}');
    }
    final total = m['total_floats'] as int;
    if (weights.lengthInBytes != total * 4) {
      throw FormatException('sign_model.f32 has ${weights.lengthInBytes} bytes, expected ${total * 4}');
    }
    // Copy so the view is aligned to 4 bytes regardless of how the asset bytes were sliced.
    final all = Float32List.view(Uint8List.fromList(weights).buffer, 0, total);
    final w = <String, Float32List>{};
    for (final t in (m['tensors'] as List)) {
      final shape = (t['shape'] as List).cast<int>();
      final n = shape.fold<int>(1, (a, b) => a * b);
      final off = t['offset'] as int;
      w[t['name'] as String] = Float32List.sublistView(all, off, off + n);
    }
    return SignModel._(w, m['seq_len'] as int, m['feature_dim'] as int, m['classes'] as int);
  }

  final Map<String, Float32List> _w;
  final int seqLen, featureDim, classes;

  Float32List _t(String n) => _w[n] ?? (throw StateError('missing tensor $n'));

  /// x: seqLen x featureDim (row-major) -> class probabilities.
  Float32List predict(Float32List x) {
    if (x.length != seqLen * featureDim) throw ArgumentError('expected ${seqLen * featureDim} values, got ${x.length}');
    final T = seqLen;
    // Dense(256)
    var h = _dense(x, T, featureDim, _t('dense_3/kernel'), _t('dense_3/bias'), 256);
    // LayerNorm + ReLU
    final gamma = _t('layer_normalization_1/gamma'), beta = _t('layer_normalization_1/beta');
    for (var t = 0; t < T; t++) {
      final o = t * 256;
      var mu = 0.0;
      for (var i = 0; i < 256; i++) {
        mu += h[o + i];
      }
      mu /= 256;
      var v = 0.0;
      for (var i = 0; i < 256; i++) {
        final d = h[o + i] - mu;
        v += d * d;
      }
      v /= 256;
      final inv = 1.0 / math.sqrt(v + 1e-3);
      for (var i = 0; i < 256; i++) {
        final y = (h[o + i] - mu) * inv * gamma[i] + beta[i];
        h[o + i] = y > 0 ? y : 0;
      }
    }
    // BiGRU(128) returning sequences: concat(forward_t, backward_t)
    final f2 = _gru(h, T, 256, 128, 'gru2_f', false);
    final b2 = _gru(h, T, 256, 128, 'gru2_b', true);
    final h2 = Float32List(T * 256);
    for (var t = 0; t < T; t++) {
      for (var i = 0; i < 128; i++) {
        h2[t * 256 + i] = f2[t * 128 + i];
        h2[t * 256 + 128 + i] = b2[t * 128 + i];
      }
    }
    // BiGRU(96) returning the last state of each direction: forward at t=T-1, backward at t=0
    final f3 = _gru(h2, T, 256, 96, 'gru3_f', false);
    final b3 = _gru(h2, T, 256, 96, 'gru3_b', true);
    final h3 = Float32List(192);
    for (var i = 0; i < 96; i++) {
      h3[i] = f3[(T - 1) * 96 + i];
      h3[96 + i] = b3[i];
    }
    final d4 = _dense(h3, 1, 192, _t('dense_4/kernel'), _t('dense_4/bias'), 128);
    for (var i = 0; i < 128; i++) {
      if (d4[i] < 0) d4[i] = 0;
    }
    final z = _dense(d4, 1, 128, _t('dense_5/kernel'), _t('dense_5/bias'), classes);
    var mx = z[0].toDouble();
    for (var i = 1; i < classes; i++) {
      if (z[i] > mx) mx = z[i];
    }
    var sum = 0.0;
    final p = Float32List(classes);
    final e = List<double>.filled(classes, 0);
    for (var i = 0; i < classes; i++) {
      e[i] = math.exp(z[i] - mx);
      sum += e[i];
    }
    for (var i = 0; i < classes; i++) {
      p[i] = e[i] / sum;
    }
    return p;
  }

  /// x: rows x inD, kernel: inD x outD (row-major) -> rows x outD
  static Float32List _dense(Float32List x, int rows, int inD, Float32List k, Float32List b, int outD) {
    final out = Float32List(rows * outD);
    final acc = Float64List(outD);
    for (var r = 0; r < rows; r++) {
      for (var j = 0; j < outD; j++) {
        acc[j] = b[j];
      }
      final xo = r * inD;
      for (var i = 0; i < inD; i++) {
        final xv = x[xo + i];
        if (xv == 0) continue;
        final ko = i * outD;
        for (var j = 0; j < outD; j++) {
          acc[j] += xv * k[ko + j];
        }
      }
      final oo = r * outD;
      for (var j = 0; j < outD; j++) {
        out[oo + j] = acc[j];
      }
    }
    return out;
  }

  /// One GRU direction (Keras reset_after=True). Returns the hidden state for every ORIGINAL time step.
  Float32List _gru(Float32List x, int T, int inD, int H, String name, bool reverse) {
    final kernel = _t('$name/kernel'), rec = _t('$name/recurrent_kernel'), bias = _t('$name/bias');
    final h3n = 3 * H;
    final b0 = Float32List.sublistView(bias, 0, h3n), b1 = Float32List.sublistView(bias, h3n, 2 * h3n);
    final xs = _dense(x, T, inD, kernel, b0, h3n); // input projections (+ input bias) for every step
    final out = Float32List(T * H);
    final h = Float64List(H);
    final hi = Float64List(h3n);
    for (var s = 0; s < T; s++) {
      final t = reverse ? T - 1 - s : s;
      for (var j = 0; j < h3n; j++) {
        hi[j] = b1[j];
      }
      for (var i = 0; i < H; i++) {
        final hv = h[i];
        if (hv == 0) continue;
        final ro = i * h3n;
        for (var j = 0; j < h3n; j++) {
          hi[j] += hv * rec[ro + j];
        }
      }
      final xo = t * h3n;
      for (var j = 0; j < H; j++) {
        final z = 1.0 / (1.0 + math.exp(-(xs[xo + j] + hi[j])));
        final r = 1.0 / (1.0 + math.exp(-(xs[xo + H + j] + hi[H + j])));
        final hh = _tanh(xs[xo + 2 * H + j] + r * hi[2 * H + j]);
        final nv = z * h[j] + (1.0 - z) * hh;
        h[j] = nv;
      }
      for (var j = 0; j < H; j++) {
        out[t * H + j] = h[j];
      }
    }
    return out;
  }

  static double _tanh(double v) {
    if (v > 20) return 1.0;
    if (v < -20) return -1.0;
    final e = math.exp(2 * v);
    return (e - 1) / (e + 1);
  }
}
