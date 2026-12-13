// Software 3D renderer for AARIZ (pure Dart, deterministic, no GPU / native code).
//
// The original app drew the avatar with three.js on a GL context. Flutter has no
// built-in 3D scene graph on every target, so the avatar is rasterised here with
// a z-buffered, deferred-shading triangle pipeline that reproduces the original
// look: same geometry, same camera model, same light rig (hemisphere + 4
// directional lights), Lambert + GGX specular, ACES filmic tone mapping (exposure
// 1.05) and sRGB output. The result is an RGBA image (transparent background)
// that the stage widget composites over the backdrop.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:vector_math/vector_math_64.dart';

import '../engine/scene.dart';
import 'glb_model.dart' show SkinnedPart;
import 'mesh.dart';

class Camera {
  Vector3 position = Vector3(0, 1.4, 2);
  Vector3 target = Vector3(0, 1.3, 0);
  double fovDeg = 30;
  double near = 0.05;
}

class DirLight {
  DirLight(String hex, double intensity, double x, double y, double z) : color = hexToLinear(hex) * intensity, dir = Vector3(x, y, z).normalized();
  final Vector3 color;
  final Vector3 dir; // direction towards the light
}

class LightRig {
  LightRig({required this.skyHex, required this.groundHex, required this.hemiIntensity, required this.lights, this.exposure = 1.05})
    : sky = hexToLinear(skyHex) * hemiIntensity,
      ground = hexToLinear(groundHex) * hemiIntensity;
  final String skyHex, groundHex;
  final double hemiIntensity, exposure;
  final Vector3 sky, ground;
  final List<DirLight> lights;

  /// The WASL stage lighting: warm key, soft fill, amber + emerald rims.
  factory LightRig.stage() => LightRig(
    skyHex: '#eef3ec',
    groundHex: '#3a3328',
    hemiIntensity: 1.05,
    lights: [
      DirLight('#fff4e6', 2.3, -1.2, 2.6, 2.6),
      DirLight('#dfeee6', 0.55, 1.8, 1.4, 1.6),
      DirLight('#e3b04b', 2.2, -1.6, 2.1, -1.8),
      DirLight('#7fd3ae', 2.0, 1.7, 1.8, -1.6),
    ],
  );
}

class _Item {
  _Item(this.node, this.geo, this.mat, this.vBase, this.tBase, [this.skin]) {
    final p = geo.positions;
    double minX = 1e9, minY = 1e9, minZ = 1e9, maxX = -1e9, maxY = -1e9, maxZ = -1e9;
    for (var i = 0; i < p.length; i += 3) {
      minX = math.min(minX, p[i]);
      maxX = math.max(maxX, p[i]);
      minY = math.min(minY, p[i + 1]);
      maxY = math.max(maxY, p[i + 1]);
      minZ = math.min(minZ, p[i + 2]);
      maxZ = math.max(maxZ, p[i + 2]);
    }
    cx = (minX + maxX) / 2;
    cy = (minY + maxY) / 2;
    cz = (minZ + maxZ) / 2;
    radius = math.sqrt(math.pow(maxX - minX, 2) + math.pow(maxY - minY, 2) + math.pow(maxZ - minZ, 2)) / 2;
  }
  double cx = 0, cy = 0, cz = 0, radius = 0;
  bool visible = true;
  final Node? node;
  final SkinnedPart? skin;
  final Geometry geo;
  final Material mat;
  final int vBase, tBase;
}

/// sRGB byte -> linear lookup.
final Float64List _lin = Float64List.fromList([for (var i = 0; i < 256; i++) srgbToLinear(i / 255)]);

// sRGB OETF lookup (linear 0..1 -> 8-bit), 4096 entries.
final Uint8List _srgbLut = () {
  final l = Uint8List(4097);
  for (var i = 0; i <= 4096; i++) {
    final c = i / 4096;
    final v = c <= 0.0031308 ? c * 12.92 : 1.055 * math.pow(c, 1 / 2.4) - 0.055;
    l[i] = (v * 255 + 0.5).floor().clamp(0, 255);
  }
  return l;
}();

/// ACES filmic tone mapping (three.js variant) + sRGB OETF; writes an opaque RGBA pixel.
void _tone(Uint8List out, int o, double rr, double rg, double rb, Uint8List lut) {
  final tr = 0.59719 * rr + 0.35458 * rg + 0.04823 * rb;
  final tg = 0.07600 * rr + 0.90834 * rg + 0.01566 * rb;
  final tb = 0.02840 * rr + 0.13383 * rg + 0.83777 * rb;
  final fr = (tr * (tr + 0.0245786) - 0.000090537) / (tr * (0.983729 * tr + 0.4329510) + 0.238081);
  final fg = (tg * (tg + 0.0245786) - 0.000090537) / (tg * (0.983729 * tg + 0.4329510) + 0.238081);
  final fb = (tb * (tb + 0.0245786) - 0.000090537) / (tb * (0.983729 * tb + 0.4329510) + 0.238081);
  out[o] = lut[_q(1.60475 * fr - 0.53108 * fg - 0.07367 * fb)];
  out[o + 1] = lut[_q(-0.10208 * fr + 1.10813 * fg - 0.00605 * fb)];
  out[o + 2] = lut[_q(-0.00327 * fr - 0.07276 * fg + 1.07602 * fb)];
  out[o + 3] = 255;
}

int _q(double v) => v <= 0 ? 0 : (v >= 1 ? 4096 : (v * 4096 + 0.5).toInt());

class SoftRenderer {
  /// Renders either a rigid-piece scene ([root]) or a skinned [model].
  SoftRenderer(Node? root, {List<SkinnedPart> skinParts = const [], int jointCount = 0}) {
    root?.traverse((n) {
      if (n.geometry != null && n.material != null) {
        _items.add(_Item(n, n.geometry!, n.material!, _vTotal, _tTotal));
        _vTotal += n.geometry!.vertexCount;
        _tTotal += n.geometry!.triangleCount;
      }
    });
    for (final part in skinParts) {
      _items.add(_Item(null, part.geometry, part.material, _vTotal, _tTotal, part));
      _vTotal += part.geometry.vertexCount;
      _tTotal += part.geometry.triangleCount;
    }
    jointMatrices = Float64List(jointCount * 16);
    _sx = Float32List(_vTotal);
    _sy = Float32List(_vTotal);
    _iw = Float32List(_vTotal);
    _wp = Float32List(_vTotal * 3);
    _wn = Float32List(_vTotal * 3);
    _vc = Float32List(_vTotal * 3);
    _tri = Int32List(_tTotal * 3);
    _triItem = Int32List(_tTotal);
    // static triangle -> global vertex index table
    var t = 0;
    for (var i = 0; i < _items.length; i++) {
      final it = _items[i];
      final idx = it.geo.indices;
      for (var k = 0; k < idx.length; k++) {
        _tri[t * 3 + (k % 3)] = it.vBase + idx[k];
        if (k % 3 == 2) {
          _triItem[t] = i;
          t++;
        }
      }
    }
  }

  /// Skin matrices (joint world * inverse bind, 16 doubles per joint). The caller fills these before [render].
  late final Float64List jointMatrices;
  final List<_Item> _items = [];
  int _vTotal = 0, _tTotal = 0;
  late Float32List _sx, _sy, _iw, _wp, _wn, _vc;
  late Int32List _tri, _triItem;

  int width = 0, height = 0;
  late Float32List _depth;
  late Int32List _triBuf;
  late Float32List _b1, _b2;
  Uint8List pixels = Uint8List(0);

  /// Flip if triangles come out inside-out (kept as a constant for clarity / tests).
  static const bool frontIsClockwiseOnScreen = true;

  int get triangleCount => _tTotal;

  void _resize(int w, int h) {
    if (w == width && h == height) return;
    width = w;
    height = h;
    _depth = Float32List(w * h);
    _triBuf = Int32List(w * h);
    _b1 = Float32List(w * h);
    _b2 = Float32List(w * h);
    pixels = Uint8List(w * h * 4);
  }

  /// Renders the scene to [pixels] (RGBA8888, transparent background).
  void render(Camera cam, LightRig rig, int w, int h) {
    _resize(w, h);
    _depth.fillRange(0, _depth.length, 0);
    _triBuf.fillRange(0, _triBuf.length, -1);
    final sw = Stopwatch()..start();
    _transform(cam, rig, w, h);
    msTransform = sw.elapsedMicroseconds / 1000;
    sw.reset();
    _rasterise();
    msRaster = sw.elapsedMicroseconds / 1000;
    sw.reset();
    _shade(cam, rig);
    msShade = sw.elapsedMicroseconds / 1000;
  }

  /// Per-phase timings of the last frame (diagnostics).
  double msTransform = 0, msRaster = 0, msShade = 0;

  void _transform(Camera cam, LightRig rig, int w, int h) {
    // view basis
    final f = (cam.target - cam.position).normalized();
    final r = f.cross(Vector3(0, 1, 0)).normalized();
    final u = r.cross(f);
    final focal = 1 / math.tan(cam.fovDeg * math.pi / 180 / 2);
    final aspect = w / h;
    final cx = cam.position.x, cy = cam.position.y, cz = cam.position.z;
    final rx = r.x, ry = r.y, rz = r.z, ux = u.x, uy = u.y, uz = u.z, fx = f.x, fy = f.y, fz = f.z;
    final halfW = w / 2, halfH = h / 2;
    for (final it in _items) {
      if (it.skin != null) {
        it.visible = true;
        _transformSkinned(it, cam, rig, w, h);
        continue;
      }
      final m = it.node!.world.storage;
      // frustum cull: skip meshes whose bounding sphere is entirely outside the view
      {
        final wx = m[0] * it.cx + m[4] * it.cy + m[8] * it.cz + m[12];
        final wy = m[1] * it.cx + m[5] * it.cy + m[9] * it.cz + m[13];
        final wz = m[2] * it.cx + m[6] * it.cy + m[10] * it.cz + m[14];
        final sx2 = m[0] * m[0] + m[1] * m[1] + m[2] * m[2];
        final sy2 = m[4] * m[4] + m[5] * m[5] + m[6] * m[6];
        final sz2 = m[8] * m[8] + m[9] * m[9] + m[10] * m[10];
        final rad = it.radius * math.sqrt(math.max(sx2, math.max(sy2, sz2)));
        final dx = wx - cx, dy = wy - cy, dz = wz - cz;
        final vz = dx * fx + dy * fy + dz * fz;
        final vx = dx * rx + dy * ry + dz * rz;
        final vy = dx * ux + dy * uy + dz * uz;
        var vis = vz + rad > cam.near;
        if (vis && vz > cam.near) {
          final lim = vz / focal;
          if ((vx.abs() - rad) * 1.0 > lim * aspect + 0 || (vy.abs() - rad) > lim) vis = false;
        }
        it.visible = vis;
        if (!vis) continue;
      }
      // normal matrix = cofactor of the upper-left 3x3 (inverse-transpose up to scale)
      final a = m[0], b = m[4], c = m[8], d = m[1], e = m[5], ff = m[9], g = m[2], hh = m[6], i = m[10];
      final c00 = e * i - ff * hh, c01 = -(d * i - ff * g), c02 = d * hh - e * g;
      final c10 = -(b * i - c * hh), c11 = a * i - c * g, c12 = -(a * hh - b * g);
      final c20 = b * ff - c * e, c21 = -(a * ff - c * d), c22 = a * e - b * d;
      final pos = it.geo.positions, nrm = it.geo.normals;
      final n = it.geo.vertexCount;
      final vertexLit = it.mat.roughness >= 0.7 && it.mat.map == null;
      final albR = it.mat.color.x, albG = it.mat.color.y, albB = it.mat.color.z;
      var o = it.vBase;
      for (var v = 0; v < n; v++, o++) {
        final px = pos[v * 3], py = pos[v * 3 + 1], pz = pos[v * 3 + 2];
        final wx = m[0] * px + m[4] * py + m[8] * pz + m[12];
        final wy = m[1] * px + m[5] * py + m[9] * pz + m[13];
        final wz = m[2] * px + m[6] * py + m[10] * pz + m[14];
        _wp[o * 3] = wx;
        _wp[o * 3 + 1] = wy;
        _wp[o * 3 + 2] = wz;
        final dx = wx - cx, dy = wy - cy, dz = wz - cz;
        final vx = dx * rx + dy * ry + dz * rz;
        final vy = dx * ux + dy * uy + dz * uz;
        final vz = dx * fx + dy * fy + dz * fz; // depth along view direction (positive in front)
        if (vz <= cam.near) {
          _iw[o] = -1; // behind the near plane: triangle is skipped
        } else {
          final iw = 1 / vz;
          _iw[o] = iw;
          _sx[o] = halfW + (vx * focal / aspect) * iw * halfW;
          _sy[o] = halfH - (vy * focal) * iw * halfH;
        }
        final nx = nrm[v * 3], ny = nrm[v * 3 + 1], nz = nrm[v * 3 + 2];
        var wnx = c00 * nx + c01 * ny + c02 * nz;
        var wny = c10 * nx + c11 * ny + c12 * nz;
        var wnz = c20 * nx + c21 * ny + c22 * nz;
        final l = math.sqrt(wnx * wnx + wny * wny + wnz * wnz);
        if (l > 0) {
          wnx /= l;
          wny /= l;
          wnz /= l;
        }
        // mirrored transforms flip the cofactor direction; keep outward by sign of det
        final det = a * c00 + b * c01 + c * c02;
        if (det < 0) {
          wnx = -wnx;
          wny = -wny;
          wnz = -wnz;
        }
        _wn[o * 3] = wnx;
        _wn[o * 3 + 1] = wny;
        _wn[o * 3 + 2] = wnz;
        if (vertexLit) {
          // rough, untextured materials (cloth, hair): Lambert + hemisphere computed per vertex
          final hk = 0.5 * wny + 0.5;
          var lr = rig.ground.x + (rig.sky.x - rig.ground.x) * hk;
          var lg = rig.ground.y + (rig.sky.y - rig.ground.y) * hk;
          var lb = rig.ground.z + (rig.sky.z - rig.ground.z) * hk;
          for (final L in rig.lights) {
            final ndl = wnx * L.dir.x + wny * L.dir.y + wnz * L.dir.z;
            if (ndl > 0) {
              lr += L.color.x * ndl;
              lg += L.color.y * ndl;
              lb += L.color.z * ndl;
            }
          }
          const invPi = 1 / math.pi;
          _vc[o * 3] = lr * invPi * albR;
          _vc[o * 3 + 1] = lg * invPi * albG;
          _vc[o * 3 + 2] = lb * invPi * albB;
        }
      }
    }
  }

  /// Linear-blend skinning + projection + per-vertex lighting for one skinned part.
  void _transformSkinned(_Item it, Camera cam, LightRig rig, int w, int h) {
    final part = it.skin!;
    final f = (cam.target - cam.position).normalized();
    final r = f.cross(Vector3(0, 1, 0)).normalized();
    final u = r.cross(f);
    final focal = 1 / math.tan(cam.fovDeg * math.pi / 180 / 2);
    final aspect = w / h;
    final cx = cam.position.x, cy = cam.position.y, cz = cam.position.z;
    final halfW = w / 2, halfH = h / 2;
    final pos = part.geometry.positions, nrm = part.geometry.normals;
    final jt = part.joints, wt = part.weights, jm = jointMatrices;
    final vertexLit = it.mat.roughness >= 0.7 && it.mat.map == null;
    final albR = it.mat.color.x, albG = it.mat.color.y, albB = it.mat.color.z;
    const invPi = 1 / math.pi;
    final n = part.geometry.vertexCount;
    var o = it.vBase;
    for (var v = 0; v < n; v++, o++) {
      final px = pos[v * 3], py = pos[v * 3 + 1], pz = pos[v * 3 + 2];
      final nx = nrm[v * 3], ny = nrm[v * 3 + 1], nz = nrm[v * 3 + 2];
      double wx = 0, wy = 0, wz = 0, wnx = 0, wny = 0, wnz = 0;
      for (var c = 0; c < 4; c++) {
        final wgt = wt[v * 4 + c];
        if (wgt <= 0) continue;
        final b = jt[v * 4 + c] * 16;
        wx += wgt * (jm[b] * px + jm[b + 4] * py + jm[b + 8] * pz + jm[b + 12]);
        wy += wgt * (jm[b + 1] * px + jm[b + 5] * py + jm[b + 9] * pz + jm[b + 13]);
        wz += wgt * (jm[b + 2] * px + jm[b + 6] * py + jm[b + 10] * pz + jm[b + 14]);
        wnx += wgt * (jm[b] * nx + jm[b + 4] * ny + jm[b + 8] * nz);
        wny += wgt * (jm[b + 1] * nx + jm[b + 5] * ny + jm[b + 9] * nz);
        wnz += wgt * (jm[b + 2] * nx + jm[b + 6] * ny + jm[b + 10] * nz);
      }
      final nl = math.sqrt(wnx * wnx + wny * wny + wnz * wnz);
      if (nl > 0) {
        wnx /= nl;
        wny /= nl;
        wnz /= nl;
      }
      _wp[o * 3] = wx;
      _wp[o * 3 + 1] = wy;
      _wp[o * 3 + 2] = wz;
      _wn[o * 3] = wnx;
      _wn[o * 3 + 1] = wny;
      _wn[o * 3 + 2] = wnz;
      final dx = wx - cx, dy = wy - cy, dz = wz - cz;
      final vx = dx * r.x + dy * r.y + dz * r.z;
      final vy = dx * u.x + dy * u.y + dz * u.z;
      final vz = dx * f.x + dy * f.y + dz * f.z;
      if (vz <= cam.near) {
        _iw[o] = -1;
      } else {
        final iw = 1 / vz;
        _iw[o] = iw;
        _sx[o] = halfW + (vx * focal / aspect) * iw * halfW;
        _sy[o] = halfH - (vy * focal) * iw * halfH;
      }
      if (vertexLit) {
        final hk = 0.5 * wny + 0.5;
        var lr = rig.ground.x + (rig.sky.x - rig.ground.x) * hk;
        var lg = rig.ground.y + (rig.sky.y - rig.ground.y) * hk;
        var lb = rig.ground.z + (rig.sky.z - rig.ground.z) * hk;
        for (final L in rig.lights) {
          final ndl = wnx * L.dir.x + wny * L.dir.y + wnz * L.dir.z;
          if (ndl > 0) {
            lr += L.color.x * ndl;
            lg += L.color.y * ndl;
            lb += L.color.z * ndl;
          }
        }
        _vc[o * 3] = lr * invPi * albR;
        _vc[o * 3 + 1] = lg * invPi * albG;
        _vc[o * 3 + 2] = lb * invPi * albB;
      }
    }
  }

  /// Nearest-neighbour texel (wrapping); returns the byte offset of the RGBA texel.
  static int _texel(PixelTexture t, double u, double v, bool flipV) {
    var uu = u - u.floorToDouble();
    var vv = v - v.floorToDouble();
    if (flipV) vv = 1 - vv;
    final tx = (uu * (t.width - 1)).round();
    final ty = (vv * (t.height - 1)).round();
    return (ty * t.width + tx) * 4;
  }

  void _rasterise() {
    final w = width, h = height;
    final depth = _depth, triBuf = _triBuf, b1b = _b1, b2b = _b2;
    for (var t = 0; t < _tTotal; t++) {
      final i0 = _tri[t * 3], i1 = _tri[t * 3 + 1], i2 = _tri[t * 3 + 2];
      final iw0 = _iw[i0], iw1 = _iw[i1], iw2 = _iw[i2];
      if (iw0 < 0 || iw1 < 0 || iw2 < 0) continue;
      final x0 = _sx[i0], y0 = _sy[i0], x1 = _sx[i1], y1 = _sy[i1], x2 = _sx[i2], y2 = _sy[i2];
      final area = (x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0);
      if (area == 0) continue;
      final item = _items[_triItem[t]];
      if (!item.visible) continue;
      final mat = item.mat;
      // front faces: counter-clockwise in NDC (y up) == clockwise on a y-down screen -> area < 0 in this convention
      final front = frontIsClockwiseOnScreen ? area < 0 : area > 0;
      if (!front && !mat.doubleSided) continue;
      var minX = math.min(x0, math.min(x1, x2)).floor();
      var maxX = math.max(x0, math.max(x1, x2)).ceil();
      var minY = math.min(y0, math.min(y1, y2)).floor();
      var maxY = math.max(y0, math.max(y1, y2)).ceil();
      if (maxX < 0 || maxY < 0 || minX >= w || minY >= h) continue;
      if (minX < 0) minX = 0;
      if (minY < 0) minY = 0;
      if (maxX > w - 1) maxX = w - 1;
      if (maxY > h - 1) maxY = h - 1;
      final inv = 1 / area;
      // barycentric edge functions, incremental
      final a0 = (y1 - y2) * inv, b0 = (x2 - x1) * inv; // lambda0 = a0*x + b0*y + c0
      final a1 = (y2 - y0) * inv, b1 = (x0 - x2) * inv;
      final px0 = minX + 0.5, py0 = minY + 0.5;
      var l0Row = ((x1 * y2 - x2 * y1) * inv) + a0 * px0 + b0 * py0;
      var l1Row = ((x2 * y0 - x0 * y2) * inv) + a1 * px0 + b1 * py0;
      final tri = t;
      final alphaTex = (mat.alphaTest && mat.map != null && item.geo.uvs != null) ? mat.map : null;
      final uvs = item.geo.uvs;
      final vb = item.vBase;
      final u0 = alphaTex != null ? uvs![(i0 - vb) * 2] : 0.0, v0 = alphaTex != null ? uvs![(i0 - vb) * 2 + 1] : 0.0;
      final u1 = alphaTex != null ? uvs![(i1 - vb) * 2] : 0.0, v1 = alphaTex != null ? uvs![(i1 - vb) * 2 + 1] : 0.0;
      final u2 = alphaTex != null ? uvs![(i2 - vb) * 2] : 0.0, v2 = alphaTex != null ? uvs![(i2 - vb) * 2 + 1] : 0.0;
      for (var y = minY; y <= maxY; y++) {
        var l0 = l0Row, l1 = l1Row;
        var idx = y * w + minX;
        for (var x = minX; x <= maxX; x++, idx++) {
          final l2 = 1 - l0 - l1;
          if (l0 >= -1e-5 && l1 >= -1e-5 && l2 >= -1e-5) {
            final z = l0 * iw0 + l1 * iw1 + l2 * iw2; // 1/w, larger = nearer
            if (z > depth[idx]) {
              final inz = 1 / z;
              final pb1 = l1 * iw1 * inz, pb2 = l2 * iw2 * inz;
              var keep = true;
              if (alphaTex != null) {
                final pb0 = 1 - pb1 - pb2;
                final o = _texel(alphaTex, u0 * pb0 + u1 * pb1 + u2 * pb2, v0 * pb0 + v1 * pb1 + v2 * pb2, mat.flipV);
                keep = alphaTex.rgba[o + 3] >= 128;
              }
              if (keep) {
                depth[idx] = z;
                triBuf[idx] = tri;
                b1b[idx] = pb1;
                b2b[idx] = pb2;
              }
            }
          }
          l0 += a0;
          l1 += a1;
        }
        l0Row += b0;
        l1Row += b1;
      }
    }
  }

  void _shade(Camera cam, LightRig rig) {
    final w = width, h = height;
    final out = pixels;
    final lights = rig.lights;
    final nl = lights.length;
    final lc = Float64List(nl * 6);
    for (var i = 0; i < nl; i++) {
      lc[i * 6] = lights[i].dir.x;
      lc[i * 6 + 1] = lights[i].dir.y;
      lc[i * 6 + 2] = lights[i].dir.z;
      lc[i * 6 + 3] = lights[i].color.x;
      lc[i * 6 + 4] = lights[i].color.y;
      lc[i * 6 + 5] = lights[i].color.z;
    }
    final skyR = rig.sky.x, skyG = rig.sky.y, skyB = rig.sky.z;
    final grR = rig.ground.x, grG = rig.ground.y, grB = rig.ground.z;
    final cx = cam.position.x, cy = cam.position.y, cz = cam.position.z;
    final exposure = rig.exposure / 0.6;
    const invPi = 1 / math.pi;
    final lut = _srgbLut;
    for (var p = 0; p < w * h; p++) {
      final tri = _triBuf[p];
      final o = p * 4;
      if (tri < 0) {
        out[o] = 0;
        out[o + 1] = 0;
        out[o + 2] = 0;
        out[o + 3] = 0;
        continue;
      }
      final item = _items[_triItem[tri]];
      final mat = item.mat;
      final i0 = _tri[tri * 3], i1 = _tri[tri * 3 + 1], i2 = _tri[tri * 3 + 2];
      final b1 = _b1[p], b2 = _b2[p], b0 = 1 - b1 - b2;
      var rr, rg, rb;
      if (mat.roughness >= 0.7 && mat.map == null) {
        rr = (_vc[i0 * 3] * b0 + _vc[i1 * 3] * b1 + _vc[i2 * 3] * b2) * exposure;
        rg = (_vc[i0 * 3 + 1] * b0 + _vc[i1 * 3 + 1] * b1 + _vc[i2 * 3 + 1] * b2) * exposure;
        rb = (_vc[i0 * 3 + 2] * b0 + _vc[i1 * 3 + 2] * b1 + _vc[i2 * 3 + 2] * b2) * exposure;
        _tone(out, o, rr, rg, rb, lut);
        continue;
      }
      final px = _wp[i0 * 3] * b0 + _wp[i1 * 3] * b1 + _wp[i2 * 3] * b2;
      final py = _wp[i0 * 3 + 1] * b0 + _wp[i1 * 3 + 1] * b1 + _wp[i2 * 3 + 1] * b2;
      final pz = _wp[i0 * 3 + 2] * b0 + _wp[i1 * 3 + 2] * b1 + _wp[i2 * 3 + 2] * b2;
      var nx = _wn[i0 * 3] * b0 + _wn[i1 * 3] * b1 + _wn[i2 * 3] * b2;
      var ny = _wn[i0 * 3 + 1] * b0 + _wn[i1 * 3 + 1] * b1 + _wn[i2 * 3 + 1] * b2;
      var nz = _wn[i0 * 3 + 2] * b0 + _wn[i1 * 3 + 2] * b1 + _wn[i2 * 3 + 2] * b2;
      var nlen = math.sqrt(nx * nx + ny * ny + nz * nz);
      if (nlen < 1e-9) nlen = 1;
      nx /= nlen;
      ny /= nlen;
      nz /= nlen;
      // view vector
      var vx = cx - px, vy = cy - py, vz = cz - pz;
      final vl = math.sqrt(vx * vx + vy * vy + vz * vz);
      vx /= vl;
      vy /= vl;
      vz /= vl;
      if (mat.doubleSided && nx * vx + ny * vy + nz * vz < 0) {
        nx = -nx;
        ny = -ny;
        nz = -nz;
      }
      var ar = mat.color.x, ag = mat.color.y, ab = mat.color.z;
      final tex = mat.map;
      if (tex != null && item.geo.uvs != null) {
        final uv = item.geo.uvs!;
        final u = uv[(i0 - item.vBase) * 2] * b0 + uv[(i1 - item.vBase) * 2] * b1 + uv[(i2 - item.vBase) * 2] * b2;
        final v = uv[(i0 - item.vBase) * 2 + 1] * b0 + uv[(i1 - item.vBase) * 2 + 1] * b1 + uv[(i2 - item.vBase) * 2 + 1] * b2;
        final ti = _texel(tex, u, v, mat.flipV);
        if (mat.opaqueMap) {
          ar *= _lin[tex.rgba[ti]];
          ag *= _lin[tex.rgba[ti + 1]];
          ab *= _lin[tex.rgba[ti + 2]];
        } else {
          final ta = tex.rgba[ti + 3] / 255;
          // the emblem sits on a cream badge: composite the texel over the base colour
          ar = ar * (1 - ta) + _lin[tex.rgba[ti]] * ta;
          ag = ag * (1 - ta) + _lin[tex.rgba[ti + 1]] * ta;
          ab = ab * (1 - ta) + _lin[tex.rgba[ti + 2]] * ta;
        }
      }
      // hemisphere (indirect diffuse)
      final hk = 0.5 * ny + 0.5;
      rr = (grR + (skyR - grR) * hk) * invPi * ar;
      rg = (grG + (skyG - grG) * hk) * invPi * ag;
      rb = (grB + (skyB - grB) * hk) * invPi * ab;
      // direct lights: Lambert + GGX (F0 = 0.04)
      final rough = math.max(mat.roughness, 0.0525);
      final alpha = rough * rough;
      final a2 = alpha * alpha;
      // GGX highlights are negligible on rough cloth (roughness >= 0.7): skip them there.
      final useSpec = rough < 0.7;
      for (var i = 0; i < nl; i++) {
        final lx = lc[i * 6], ly = lc[i * 6 + 1], lz = lc[i * 6 + 2];
        final ndl = nx * lx + ny * ly + nz * lz;
        if (ndl <= 0) continue;
        final lr = lc[i * 6 + 3] * ndl, lg = lc[i * 6 + 4] * ndl, lb = lc[i * 6 + 5] * ndl;
        // diffuse
        rr += lr * invPi * ar;
        rg += lg * invPi * ag;
        rb += lb * invPi * ab;
        if (!useSpec) continue;
        // specular
        var hx = lx + vx, hy = ly + vy, hz = lz + vz;
        final hl = math.sqrt(hx * hx + hy * hy + hz * hz);
        if (hl < 1e-9) continue;
        hx /= hl;
        hy /= hl;
        hz /= hl;
        final ndh = math.max(0.0, nx * hx + ny * hy + nz * hz);
        final ndv = math.max(1e-4, nx * vx + ny * vy + nz * vz);
        final vdh = math.max(0.0, vx * hx + vy * hy + vz * hz);
        final dd = ndh * ndh * (a2 - 1) + 1;
        final dGgx = a2 * invPi / (dd * dd);
        final gv = ndl * math.sqrt(ndv * ndv * (1 - a2) + a2);
        final gl = ndv * math.sqrt(ndl * ndl * (1 - a2) + a2);
        final vis = 0.5 / math.max(gv + gl, 1e-6);
        final fm = 1 - vdh;
        final fm2 = fm * fm;
        final fres = 0.04 + 0.96 * fm2 * fm2 * fm;
        final spec = fres * vis * dGgx;
        rr += lr * spec;
        rg += lg * spec;
        rb += lb * spec;
      }
      _tone(out, o, rr * exposure, rg * exposure, rb * exposure, lut);
    }
  }
}

/// Orbit camera state: spherical coordinates around [target] (like three.js Spherical).
class Orbit {
  Orbit(this.target, this.radius, this.phi, this.theta);
  Vector3 target;
  double radius, phi, theta;
  Orbit copy() => Orbit(target.clone(), radius, phi, theta);

  factory Orbit.fromPose(List<double> pos, List<double> target) {
    final off = Vector3(pos[0] - target[0], pos[1] - target[1], pos[2] - target[2]);
    final r = off.length;
    return Orbit(Vector3(target[0], target[1], target[2]), r, math.acos((off.y / r).clamp(-1.0, 1.0)), math.atan2(off.x, off.z));
  }

  Vector3 position() => Vector3(radius * math.sin(phi) * math.sin(theta), radius * math.cos(phi), radius * math.sin(phi) * math.cos(theta)) + target;
}
