// Procedural geometry (sphere, lathe, capsule, torus, circle, cylinder,
// rounded box) following three.js' conventions: counter-clockwise outward
// winding, smooth outward normals.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:vector_math/vector_math_64.dart';

class Geometry {
  Geometry(this.positions, this.normals, this.indices, [this.uvs]);
  final Float32List positions;
  final Float32List normals;
  final Uint16List indices;
  final Float32List? uvs;
  int get vertexCount => positions.length ~/ 3;
  int get triangleCount => indices.length ~/ 3;
}

class PixelTexture {
  PixelTexture(this.width, this.height, this.rgba);
  final int width, height;
  final Uint8List rgba; // straight alpha, rows top-to-bottom
}

double srgbToLinear(double c) => c <= 0.04045 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();

Vector3 hexToLinear(String hex) {
  var h = hex.replaceFirst('#', '');
  if (h.length == 3) h = h.split('').map((c) => '$c$c').join();
  final v = int.parse(h, radix: 16);
  return Vector3(srgbToLinear(((v >> 16) & 255) / 255), srgbToLinear(((v >> 8) & 255) / 255), srgbToLinear((v & 255) / 255));
}

class Material {
  Material(String hex, {this.roughness = 0.62, this.map, this.doubleSided = false, this.alphaTest = false, this.opaqueMap = false, this.flipV = true})
    : color = hexToLinear(hex);
  final Vector3 color; // linear RGB
  double roughness;
  PixelTexture? map;
  bool doubleSided;

  /// Alpha-tested cards (hair, lashes): texels with alpha < 0.5 are discarded.
  bool alphaTest;

  /// The map is a full diffuse texture (not an overlay composited on the base colour).
  bool opaqueMap;

  /// three.js-style textures have v = 0 at the bottom; glTF textures have v = 0 at the top.
  bool flipV;
  void setHex(String hex) => color.setFrom(hexToLinear(hex));
  void setFrom(Vector3 linear) => color.setFrom(linear);
}

class _Builder {
  final List<double> p = [], n = [], uv = [];
  final List<int> idx = [];
  int get count => p.length ~/ 3;
  void v(double x, double y, double z, double nx, double ny, double nz, [double u = 0, double w = 0]) {
    p.addAll([x, y, z]);
    n.addAll([nx, ny, nz]);
    uv.addAll([u, w]);
  }

  void tri(int a, int b, int c) => idx.addAll([a, b, c]);
  Geometry build({bool withUv = false, bool fixWinding = false}) {
    if (fixWinding) {
      for (var t = 0; t < idx.length; t += 3) {
        final a = idx[t] * 3, b = idx[t + 1] * 3, c = idx[t + 2] * 3;
        final ux = p[b] - p[a], uy = p[b + 1] - p[a + 1], uz = p[b + 2] - p[a + 2];
        final vx = p[c] - p[a], vy = p[c + 1] - p[a + 1], vz = p[c + 2] - p[a + 2];
        final cx = uy * vz - uz * vy, cy = uz * vx - ux * vz, cz = ux * vy - uy * vx;
        final d = cx * (n[a] + n[b] + n[c]) + cy * (n[a + 1] + n[b + 1] + n[c + 1]) + cz * (n[a + 2] + n[b + 2] + n[c + 2]);
        if (d < 0) {
          final tmp = idx[t + 1];
          idx[t + 1] = idx[t + 2];
          idx[t + 2] = tmp;
        }
      }
    }
    return _make(withUv);
  }

  Geometry _make(bool withUv) => Geometry(Float32List.fromList(p), Float32List.fromList(n), Uint16List.fromList(idx), withUv ? Float32List.fromList(uv) : null);
}

Geometry sphereGeometry(
  double radius,
  int wSeg,
  int hSeg, {
  double phiStart = 0,
  double phiLength = math.pi * 2,
  double thetaStart = 0,
  double thetaLength = math.pi,
}) {
  final b = _Builder();
  final thetaEnd = math.min(thetaStart + thetaLength, math.pi);
  final grid = <List<int>>[];
  var index = 0;
  for (var iy = 0; iy <= hSeg; iy++) {
    final row = <int>[];
    final v = iy / hSeg;
    for (var ix = 0; ix <= wSeg; ix++) {
      final u = ix / wSeg;
      final x = -radius * math.cos(phiStart + u * phiLength) * math.sin(thetaStart + v * thetaLength);
      final y = radius * math.cos(thetaStart + v * thetaLength);
      final z = radius * math.sin(phiStart + u * phiLength) * math.sin(thetaStart + v * thetaLength);
      final l = math.sqrt(x * x + y * y + z * z);
      b.v(x, y, z, x / l, y / l, z / l, u, 1 - v);
      row.add(index++);
    }
    grid.add(row);
  }
  for (var iy = 0; iy < hSeg; iy++) {
    for (var ix = 0; ix < wSeg; ix++) {
      final a = grid[iy][ix + 1], bb = grid[iy][ix], c = grid[iy + 1][ix], d = grid[iy + 1][ix + 1];
      if (iy != 0 || thetaStart > 0) b.tri(a, bb, d);
      if (iy != hSeg - 1 || thetaEnd < math.pi) b.tri(bb, c, d);
    }
  }
  return b.build();
}

/// Surface of revolution around Y. [pts] are (radius, y) profile points.
Geometry latheGeometry(List<List<double>> pts, int segments) {
  final b = _Builder();
  final len = pts.length;
  // 2D profile normals, smoothed across neighbouring segments
  final nrm = <List<double>>[];
  for (var j = 0; j < len; j++) {
    double nx = 0, ny = 0;
    if (j > 0) {
      final dx = pts[j][0] - pts[j - 1][0], dy = pts[j][1] - pts[j - 1][1];
      final l = math.sqrt(dx * dx + dy * dy);
      if (l > 0) {
        nx += dy / l;
        ny += -dx / l;
      }
    }
    if (j < len - 1) {
      final dx = pts[j + 1][0] - pts[j][0], dy = pts[j + 1][1] - pts[j][1];
      final l = math.sqrt(dx * dx + dy * dy);
      if (l > 0) {
        nx += dy / l;
        ny += -dx / l;
      }
    }
    final l = math.sqrt(nx * nx + ny * ny);
    nrm.add(l > 0 ? [nx / l, ny / l] : [1.0, 0.0]);
  }
  for (var i = 0; i <= segments; i++) {
    final phi = i / segments * math.pi * 2;
    final s = math.sin(phi), c = math.cos(phi);
    for (var j = 0; j < len; j++) {
      b.v(pts[j][0] * s, pts[j][1], pts[j][0] * c, nrm[j][0] * s, nrm[j][1], nrm[j][0] * c, i / segments, j / (len - 1));
    }
  }
  for (var i = 0; i < segments; i++) {
    for (var j = 0; j < len - 1; j++) {
      final base = j + i * len;
      final a = base, bb = base + len, c = base + len + 1, d = base + 1;
      b.tri(a, bb, d);
      b.tri(c, d, bb);
    }
  }
  return b.build();
}

/// Capsule along Y spanning y in [-length/2 - r, length/2 + r].
Geometry capsuleGeometry(double radius, double length, {int capSegments = 6, int radialSegments = 14}) {
  final pts = <List<double>>[];
  final h = length / 2;
  for (var i = 0; i <= capSegments; i++) {
    final a = -math.pi / 2 + (i / capSegments) * (math.pi / 2); // -90° .. 0°
    pts.add([math.cos(a) * radius, -h + math.sin(a) * radius]);
  }
  for (var i = 0; i <= capSegments; i++) {
    final a = (i / capSegments) * (math.pi / 2); // 0° .. 90°
    pts.add([math.cos(a) * radius, h + math.sin(a) * radius]);
  }
  pts[0][0] = 0;
  pts.last[0] = 0;
  return latheGeometry(pts, radialSegments);
}

Geometry torusGeometry(double radius, double tube, int radialSegments, int tubularSegments, {double arc = math.pi * 2}) {
  final b = _Builder();
  for (var j = 0; j <= radialSegments; j++) {
    for (var i = 0; i <= tubularSegments; i++) {
      final u = i / tubularSegments * arc;
      final v = j / radialSegments * math.pi * 2;
      final x = (radius + tube * math.cos(v)) * math.cos(u);
      final y = (radius + tube * math.cos(v)) * math.sin(u);
      final z = tube * math.sin(v);
      final cx = radius * math.cos(u), cy = radius * math.sin(u);
      final nx = x - cx, ny = y - cy, nz = z;
      final l = math.sqrt(nx * nx + ny * ny + nz * nz);
      b.v(x, y, z, nx / l, ny / l, nz / l);
    }
  }
  for (var j = 1; j <= radialSegments; j++) {
    for (var i = 1; i <= tubularSegments; i++) {
      final a = (tubularSegments + 1) * j + i - 1;
      final bb = (tubularSegments + 1) * (j - 1) + i - 1;
      final c = (tubularSegments + 1) * (j - 1) + i;
      final d = (tubularSegments + 1) * j + i;
      b.tri(a, bb, d);
      b.tri(bb, c, d);
    }
  }
  return b.build();
}

Geometry circleGeometry(double radius, int segments) {
  final b = _Builder();
  b.v(0, 0, 0, 0, 0, 1, 0.5, 0.5);
  for (var i = 0; i <= segments; i++) {
    final a = i / segments * math.pi * 2;
    final x = radius * math.cos(a), y = radius * math.sin(a);
    b.v(x, y, 0, 0, 0, 1, (math.cos(a) + 1) / 2, (math.sin(a) + 1) / 2);
  }
  for (var i = 1; i <= segments; i++) {
    b.tri(i, i + 1, 0);
  }
  return b.build(withUv: true);
}

Geometry cylinderGeometry(double rTop, double rBottom, double height, int radial) {
  final b = _Builder();
  final h = height / 2;
  final slope = (rBottom - rTop) / height;
  for (var i = 0; i <= radial; i++) {
    final u = i / radial;
    final th = u * math.pi * 2;
    final s = math.sin(th), c = math.cos(th);
    final l = math.sqrt(1 + slope * slope);
    b.v(rTop * s, h, rTop * c, s / l, slope / l, c / l, u, 0);
    b.v(rBottom * s, -h, rBottom * c, s / l, slope / l, c / l, u, 1);
  }
  for (var i = 0; i < radial; i++) {
    final a = i * 2, bb = i * 2 + 1, c = (i + 1) * 2, d = (i + 1) * 2 + 1;
    b.tri(a, bb, c);
    b.tri(bb, d, c);
  }
  for (final top in [true, false]) {
    final r = top ? rTop : rBottom;
    final y = top ? h : -h;
    final ny = top ? 1.0 : -1.0;
    final center = b.count;
    b.v(0, y, 0, 0, ny, 0);
    for (var i = 0; i <= radial; i++) {
      final th = i / radial * math.pi * 2;
      b.v(r * math.sin(th), y, r * math.cos(th), 0, ny, 0);
    }
    for (var i = 0; i < radial; i++) {
      if (top) {
        b.tri(center + i + 1, center + i + 2, center);
      } else {
        b.tri(center + i + 2, center + i + 1, center);
      }
    }
  }
  return b.build();
}

/// Box with rounded edges (width x height x depth), like three's RoundedBoxGeometry.
Geometry roundedBoxGeometry(double w, double h, double d, int segments, double radius) {
  final b = _Builder();
  final n = segments * 2 + 2; // vertices per face edge
  final half = Vector3(w / 2, h / 2, d / 2);
  final inner = Vector3(half.x - radius, half.y - radius, half.z - radius);
  // six faces; each face grid of (n x n) points on the unit cube surface
  const faces = [
    [0, 1, 2, 1.0], // +X : u->z? defined below via axes
  ];
  faces.length; // silence lints
  final axes = <List<List<int>>>[
    // [normal axis, sign], u axis, v axis
    [
      [0, 1],
      [2, 1],
      [1, 1],
    ], // +X
    [
      [0, -1],
      [2, -1],
      [1, 1],
    ], // -X
    [
      [1, 1],
      [0, 1],
      [2, -1],
    ], // +Y
    [
      [1, -1],
      [0, 1],
      [2, 1],
    ], // -Y
    [
      [2, 1],
      [0, 1],
      [1, 1],
    ], // +Z
    [
      [2, -1],
      [0, -1],
      [1, 1],
    ], // -Z
  ];
  for (final f in axes) {
    final na = f[0][0], ns = f[0][1], ua = f[1][0], us = f[1][1], va = f[2][0], vs = f[2][1];
    final base = b.count;
    for (var j = 0; j < n; j++) {
      for (var i = 0; i < n; i++) {
        final u = (i / (n - 1)) * 2 - 1;
        final v = (j / (n - 1)) * 2 - 1;
        final c = [0.0, 0.0, 0.0];
        c[na] = ns.toDouble();
        c[ua] = u * us;
        c[va] = v * vs;
        // clamp to inner box, push out along the residual by `radius`
        final cl = [0.0, 0.0, 0.0];
        for (var k = 0; k < 3; k++) {
          cl[k] = (c[k] * half[k]).clamp(-inner[k], inner[k]).toDouble();
        }
        final dx = c[0] * half.x - cl[0], dy = c[1] * half.y - cl[1], dz = c[2] * half.z - cl[2];
        final l = math.sqrt(dx * dx + dy * dy + dz * dz);
        final nx = l > 0 ? dx / l : (na == 0 ? ns.toDouble() : 0.0);
        final ny = l > 0 ? dy / l : (na == 1 ? ns.toDouble() : 0.0);
        final nz = l > 0 ? dz / l : (na == 2 ? ns.toDouble() : 0.0);
        b.v(cl[0] + nx * radius, cl[1] + ny * radius, cl[2] + nz * radius, nx, ny, nz);
      }
    }
    for (var j = 0; j < n - 1; j++) {
      for (var i = 0; i < n - 1; i++) {
        final a = base + j * n + i, bb = a + 1, c = a + n, d = c + 1;
        b.tri(a, c, bb);
        b.tri(bb, c, d);
      }
    }
  }
  return b.build(fixWinding: true);
}
