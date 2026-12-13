// Camera frame -> upright RGB, the input the desktop pipeline gives MediaPipe.
//
// Desktop (sign_pipeline.py / live_llm.py): an upright, NOT mirrored BGR webcam frame, converted to RGB and
// downscaled only if wider than 640 px (resize_frame, cv2.INTER_LINEAR). Here:
//   * Android (CameraX) delivers raw sensor-oriented YUV_420_888 / NV21; it is rotated CLOCKWISE by the
//     camera's sensorOrientation to be upright for a portrait-held phone (the app is portrait-only).
//   * iOS delivers BGRA8888 already oriented by the plugin; pass rotation 0 unless the plugin says otherwise.
//   * The model input must be un-mirrored (the desktop pipeline feeds the raw webcam frame and mirrors only what
//     it draws). Android front-camera analysis frames are already un-mirrored; on iOS the camera plugin marks
//     the front-camera connection as mirrored, so [mirror] flips those frames back.
//   * YUV -> RGB uses the BT.601 full-range matrix (Android's YuvImage / camera convention).
import 'dart:typed_data';

enum FramePixelFormat { yuv420, nv21, bgra8888 }

class RawFramePlane {
  RawFramePlane(this.bytes, this.bytesPerRow, this.bytesPerPixel);
  final Uint8List bytes;
  final int bytesPerRow, bytesPerPixel;
}

class RgbFrame {
  RgbFrame(this.rgb, this.width, this.height);
  final Uint8List rgb; // width * height * 3
  final int width, height;
  double get aspect => width / height;
}

const int maxFrameWidth = 640; // MAX_FRAME_WIDTH in sign_pipeline.py

int _clamp8(int v) => v < 0 ? 0 : (v > 255 ? 255 : v);

/// REFERENCE implementation (simple per-pixel code that was verified against NumPy). Slow; kept so a test can
/// prove [convertFrame] returns exactly the same bytes. Do not use at runtime.
RgbFrame convertFrameReference({
  required FramePixelFormat format,
  required int width,
  required int height,
  required List<RawFramePlane> planes,
  required int rotation,
  bool mirror = false,
}) {
  if (rotation % 90 != 0) throw ArgumentError('rotation must be a multiple of 90');
  final r = ((rotation % 360) + 360) % 360;
  final ow = (r == 90 || r == 270) ? height : width;
  final oh = (r == 90 || r == 270) ? width : height;
  final out = Uint8List(ow * oh * 3);

  // source pixel accessor producing (r,g,b) written into out at [o]
  late void Function(int sx, int sy, int o) put;
  switch (format) {
    case FramePixelFormat.yuv420:
      final y = planes[0], u = planes[1], v = planes[2];
      put = (sx, sy, o) {
        final yy = y.bytes[sy * y.bytesPerRow + sx * y.bytesPerPixel];
        final cx = sx >> 1, cy = sy >> 1;
        final uu = u.bytes[cy * u.bytesPerRow + cx * u.bytesPerPixel] - 128;
        final vv = v.bytes[cy * v.bytesPerRow + cx * v.bytesPerPixel] - 128;
        out[o] = _clamp8(yy + ((91881 * vv) >> 16)); // 1.402
        out[o + 1] = _clamp8(yy - ((22554 * uu + 46802 * vv) >> 16)); // 0.344136, 0.714136
        out[o + 2] = _clamp8(yy + ((116130 * uu) >> 16)); // 1.772
      };
    case FramePixelFormat.nv21:
      final p = planes[0];
      final stride = p.bytesPerRow > 0 ? p.bytesPerRow : width;
      final vuBase = stride * height;
      put = (sx, sy, o) {
        final yy = p.bytes[sy * stride + sx];
        final c = vuBase + (sy >> 1) * stride + (sx & ~1);
        final vv = p.bytes[c] - 128, uu = p.bytes[c + 1] - 128;
        out[o] = _clamp8(yy + ((91881 * vv) >> 16));
        out[o + 1] = _clamp8(yy - ((22554 * uu + 46802 * vv) >> 16));
        out[o + 2] = _clamp8(yy + ((116130 * uu) >> 16));
      };
    case FramePixelFormat.bgra8888:
      final p = planes[0];
      put = (sx, sy, o) {
        final i = sy * p.bytesPerRow + sx * 4;
        out[o] = p.bytes[i + 2];
        out[o + 1] = p.bytes[i + 1];
        out[o + 2] = p.bytes[i];
      };
  }

  var o = 0;
  for (var oy = 0; oy < oh; oy++) {
    for (var oxi = 0; oxi < ow; oxi++) {
      final ox = mirror ? ow - 1 - oxi : oxi;
      final int sx, sy;
      switch (r) {
        case 90:
          sx = oy;
          sy = height - 1 - ox;
        case 180:
          sx = width - 1 - ox;
          sy = height - 1 - oy;
        case 270:
          sx = width - 1 - oy;
          sy = ox;
        default:
          sx = ox;
          sy = oy;
      }
      put(sx, sy, o);
      o += 3;
    }
  }
  return RgbFrame(out, ow, oh);
}

/// Converts and rotates in one pass. [rotation] = clockwise degrees (0, 90, 180, 270); [mirror] flips the
/// result horizontally (applied after the rotation). Output is byte-identical to [convertFrameReference].
///
/// Speed (no change in result): the frame is read in source order, the chroma of each 2x2 block is computed once,
/// multiplications and clamping are table look-ups, and rotation + mirror collapse into one linear output index.
RgbFrame convertFrame({
  required FramePixelFormat format,
  required int width,
  required int height,
  required List<RawFramePlane> planes,
  required int rotation,
  bool mirror = false,
}) {
  if (rotation % 90 != 0) throw ArgumentError('rotation must be a multiple of 90');
  final r = ((rotation % 360) + 360) % 360;
  final odd = (width & 1) != 0 || (height & 1) != 0;
  if (odd && format != FramePixelFormat.bgra8888) {
    return convertFrameReference(format: format, width: width, height: height, planes: planes, rotation: rotation, mirror: mirror);
  }
  final ow = (r == 90 || r == 270) ? height : width;
  final oh = (r == 90 || r == 270) ? width : height;
  final out = Uint8List(ow * oh * 3);

  // output (ox, oy) of source pixel (x, y):  ox = px*x + qx*y + rx ;  oy = py*x + qy*y + ry
  int px, qx, rx, py, qy, ry;
  switch (r) {
    case 90:
      (px, qx, rx, py, qy, ry) = (0, -1, height - 1, 1, 0, 0);
    case 180:
      (px, qx, rx, py, qy, ry) = (-1, 0, width - 1, 0, -1, height - 1);
    case 270:
      (px, qx, rx, py, qy, ry) = (0, 1, 0, -1, 0, width - 1);
    default:
      (px, qx, rx, py, qy, ry) = (1, 0, 0, 0, 1, 0);
  }
  if (mirror) {
    px = -px;
    qx = -qx;
    rx = ow - 1 - rx;
  }
  // flat byte index of the output pixel:  idx = A*x + B*y + C
  final aStep = (py * ow + px) * 3, bStep = (qy * ow + qx) * 3, cBase = (ry * ow + rx) * 3;

  final clip = _clipTable;
  switch (format) {
    case FramePixelFormat.yuv420:
      final yp = planes[0], up = planes[1], vp = planes[2];
      final yb = yp.bytes, ub = up.bytes, vb = vp.bytes;
      final yr = yp.bytesPerRow, ypx = yp.bytesPerPixel;
      final ur = up.bytesPerRow, upx = up.bytesPerPixel, vr = vp.bytesPerRow, vpx = vp.bytesPerPixel;
      final vrT = _vrTable, ubT = _ubTable;
      for (var sy = 0; sy < height; sy += 2) {
        final y0 = sy * yr, y1 = y0 + yr;
        final cu = (sy >> 1) * ur, cv = (sy >> 1) * vr;
        final rowIdx = bStep * sy + cBase;
        for (var sx = 0; sx < width; sx += 2) {
          final uRaw = ub[cu + (sx >> 1) * upx], vRaw = vb[cv + (sx >> 1) * vpx];
          final ro = vrT[vRaw] + 256, bo = ubT[uRaw] + 256;
          final go = ((22554 * (uRaw - 128) + 46802 * (vRaw - 128)) >> 16) - 256; // subtracted below
          final i00 = rowIdx + aStep * sx;
          final i10 = i00 + aStep, i01 = i00 + bStep, i11 = i01 + aStep;
          final xo = sx * ypx, xo1 = xo + ypx;
          var yy = yb[y0 + xo];
          out[i00] = clip[yy + ro];
          out[i00 + 1] = clip[yy - go];
          out[i00 + 2] = clip[yy + bo];
          yy = yb[y0 + xo1];
          out[i10] = clip[yy + ro];
          out[i10 + 1] = clip[yy - go];
          out[i10 + 2] = clip[yy + bo];
          yy = yb[y1 + xo];
          out[i01] = clip[yy + ro];
          out[i01 + 1] = clip[yy - go];
          out[i01 + 2] = clip[yy + bo];
          yy = yb[y1 + xo1];
          out[i11] = clip[yy + ro];
          out[i11 + 1] = clip[yy - go];
          out[i11 + 2] = clip[yy + bo];
        }
      }
    case FramePixelFormat.nv21:
      final p = planes[0];
      final pb = p.bytes;
      final stride = p.bytesPerRow > 0 ? p.bytesPerRow : width;
      final vuBase = stride * height;
      final vrT = _vrTable, ubT = _ubTable;
      for (var sy = 0; sy < height; sy += 2) {
        final y0 = sy * stride, y1 = y0 + stride;
        final cRow = vuBase + (sy >> 1) * stride;
        final rowIdx = bStep * sy + cBase;
        for (var sx = 0; sx < width; sx += 2) {
          final vRaw = pb[cRow + sx], uRaw = pb[cRow + sx + 1];
          final ro = vrT[vRaw] + 256, bo = ubT[uRaw] + 256;
          final go = ((22554 * (uRaw - 128) + 46802 * (vRaw - 128)) >> 16) - 256;
          final i00 = rowIdx + aStep * sx;
          final i10 = i00 + aStep, i01 = i00 + bStep, i11 = i01 + aStep;
          var yy = pb[y0 + sx];
          out[i00] = clip[yy + ro];
          out[i00 + 1] = clip[yy - go];
          out[i00 + 2] = clip[yy + bo];
          yy = pb[y0 + sx + 1];
          out[i10] = clip[yy + ro];
          out[i10 + 1] = clip[yy - go];
          out[i10 + 2] = clip[yy + bo];
          yy = pb[y1 + sx];
          out[i01] = clip[yy + ro];
          out[i01 + 1] = clip[yy - go];
          out[i01 + 2] = clip[yy + bo];
          yy = pb[y1 + sx + 1];
          out[i11] = clip[yy + ro];
          out[i11 + 1] = clip[yy - go];
          out[i11 + 2] = clip[yy + bo];
        }
      }
    case FramePixelFormat.bgra8888:
      final p = planes[0];
      final pb = p.bytes;
      final pr = p.bytesPerRow;
      for (var sy = 0; sy < height; sy++) {
        var i = sy * pr;
        var o = bStep * sy + cBase;
        for (var sx = 0; sx < width; sx++) {
          out[o] = pb[i + 2];
          out[o + 1] = pb[i + 1];
          out[o + 2] = pb[i];
          i += 4;
          o += aStep;
        }
      }
  }
  return RgbFrame(out, ow, oh);
}

// ---- tables for the fast path (same fixed-point coefficients as the reference: 1.402 / 0.344136 / 0.714136 / 1.772)
final Int32List _vrTable = Int32List.fromList([for (var v = 0; v < 256; v++) (91881 * (v - 128)) >> 16]);
final Int32List _ubTable = Int32List.fromList([for (var u = 0; u < 256; u++) (116130 * (u - 128)) >> 16]);
// clip[i] = clamp(i - 256, 0, 255): index = luma + offset + 256 (offsets are within -256..+256)
final Uint8List _clipTable = Uint8List.fromList([for (var i = 0; i < 1024; i++) (i - 256).clamp(0, 255)]);

/// resize_frame(): downscale to [maxWidth] wide (aspect kept), like cv2.resize(..., (640, round(h * 640 / w))) with the
/// default INTER_LINEAR - including OpenCV's 11-bit fixed-point arithmetic. Frames not wider than [maxWidth] are
/// returned untouched. Column/row weights are cached per size.
RgbFrame resizeFrame(RgbFrame f, {int maxWidth = maxFrameWidth}) {
  if (f.width <= maxWidth) return f;
  final nw = maxWidth;
  final nh = _roundHalfEven(f.height * maxWidth / f.width).clamp(2, 1 << 20); // int(round(h * 640 / w))
  final sw = f.width, sh = f.height;
  final cx = _axis(sw, nw), cy = _axis(sh, nh);
  final src = f.rgb;
  final out = Uint8List(nw * nh * 3);
  final xi = cx.idx, xa = cx.w0, yi = cy.idx, ya = cy.w0;
  // horizontally resized rows (scaled by 2^11), computed on demand and cached for two source rows
  final rowA = Int32List(nw * 3), rowB = Int32List(nw * 3);
  var cachedA = -1, cachedB = -1;
  var bufA = rowA, bufB = rowB;

  void hrow(int sy, Int32List dst) {
    final rowBase = sy * sw * 3;
    var d = 0;
    for (var x = 0; x < nw; x++) {
      final s = rowBase + xi[x] * 3;
      final a0 = xa[x], a1 = 2048 - a0;
      // at the right edge xi == sw-1 and a0 == 2048, so the (non-existent) neighbour has weight 0
      final n = xa[x] == 2048 ? 0 : 3;
      dst[d] = src[s] * a0 + src[s + n] * a1;
      dst[d + 1] = src[s + 1] * a0 + src[s + 1 + n] * a1;
      dst[d + 2] = src[s + 2] * a0 + src[s + 2 + n] * a1;
      d += 3;
    }
  }

  var o = 0;
  for (var y = 0; y < nh; y++) {
    final s0 = yi[y];
    final b0 = ya[y], b1 = 2048 - b0;
    final s1 = b0 == 2048 ? s0 : s0 + 1;
    Int32List top, bot;
    if (cachedA == s0) {
      top = bufA;
    } else if (cachedB == s0) {
      top = bufB;
    } else {
      // reuse the buffer that is not holding s1 if possible
      final target = cachedA == s1 ? bufB : bufA;
      hrow(s0, target);
      if (identical(target, bufA)) {
        cachedA = s0;
      } else {
        cachedB = s0;
      }
      top = target;
    }
    if (s1 == s0) {
      bot = top;
    } else if (cachedA == s1) {
      bot = bufA;
    } else if (cachedB == s1) {
      bot = bufB;
    } else {
      final target = identical(top, bufA) ? bufB : bufA;
      hrow(s1, target);
      if (identical(target, bufA)) {
        cachedA = s1;
      } else {
        cachedB = s1;
      }
      bot = target;
    }
    for (var i = 0; i < nw * 3; i++) {
      final v = (top[i] * b0 + bot[i] * b1 + (1 << 21)) >> 22;
      out[o++] = v < 0 ? 0 : (v > 255 ? 255 : v);
    }
  }
  return RgbFrame(out, nw, nh);
}

class _Axis {
  _Axis(this.idx, this.w0);
  final Int32List idx; // source index of the left/top sample
  final Int32List w0; // weight of that sample, scaled by 2048 (the other sample gets 2048 - w0)
}

final Map<int, _Axis> _axisCache = {};

/// OpenCV INTER_LINEAR sample positions and 11-bit weights for one axis.
_Axis _axis(int src, int dst) {
  final key = src * 100003 + dst;
  final hit = _axisCache[key];
  if (hit != null) return hit;
  final scale = src / dst;
  final idx = Int32List(dst), w0 = Int32List(dst);
  for (var d = 0; d < dst; d++) {
    var f = (d + 0.5) * scale - 0.5;
    var s = f.floor();
    f -= s;
    if (s < 0) {
      s = 0;
      f = 0;
    }
    if (s >= src - 1) {
      s = src - 1;
      f = 0;
    }
    idx[d] = s;
    w0[d] = ((1 - f) * 2048).round(); // rint; f == 0 -> 2048 (no neighbour)
  }
  if (_axisCache.length > 16) _axisCache.clear();
  return _axisCache[key] = _Axis(idx, w0);
}

int _roundHalfEven(double v) {
  final f = v.floorToDouble();
  final d = v - f;
  if (d < 0.5) return f.toInt();
  if (d > 0.5) return f.toInt() + 1;
  return f.toInt().isEven ? f.toInt() : f.toInt() + 1;
}
