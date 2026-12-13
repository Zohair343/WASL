// A skinned character loaded from the compact files produced by
// tool/convert_avatar_glb.py (skeleton + meshes + diffuse textures).
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:vector_math/vector_math_64.dart';

import '../engine/avatar/rig.dart' show Dims;
import '../engine/scene.dart';
import 'mesh.dart';

class SkinnedPart {
  SkinnedPart(this.name, this.geometry, this.joints, this.weights, this.material, this.colorHex);
  final String name;
  final String colorHex;

  /// Rest-pose positions/normals/uvs/indices (the same container the rigid meshes use).
  final Geometry geometry;

  /// 4 joint indices and 4 weights per vertex.
  final Uint16List joints;
  final Float32List weights;
  final Material material;
}

typedef AssetBytes = Future<Uint8List> Function(String path);

class AvatarModel {
  AvatarModel._(this.root, this.joints, this.byName, this.inverseBind, this.parts, this.dims, this.landmarks);

  /// Wrapper node: carries the character's root transform (entrance turn / step).
  final Node root;
  final List<Node> joints;
  final Map<String, Node> byName;

  /// Inverse bind matrices (identity for joints without skin weights).
  final List<Matrix4> inverseBind;
  final List<SkinnedPart> parts;

  /// Body proportions and landmark table measured from this model (profile.json).
  final Dims dims;
  final Map<String, List<double>> landmarks;

  int get triangleCount => parts.fold(0, (n, p) => n + p.geometry.triangleCount);

  /// Writes joint-world * inverse-bind for every joint (16 doubles each, column-major) into [out].
  void fillSkinMatrices(Float64List out) {
    final tmp = Matrix4.zero();
    for (var k = 0; k < joints.length; k++) {
      tmp
        ..setFrom(joints[k].world)
        ..multiply(inverseBind[k]);
      out.setRange(k * 16, k * 16 + 16, tmp.storage);
    }
  }

  Node j(String name) => byName[name]!;
  Node? tryJ(String name) => byName[name];

  static Future<AvatarModel> load(AssetBytes read, {String dir = 'assets/avatar'}) async {
    final meta = jsonDecode(utf8.decode(await read('$dir/model.json'))) as Map<String, dynamic>;
    final bin = await read('$dir/model.bin');
    final data = ByteData.sublistView(bin);

    final wrapper = Node('model');
    final joints = <Node>[];
    final byName = <String, Node>{};
    final ibm = <Matrix4>[];
    for (final e in (meta['joints'] as List).cast<Map<String, dynamic>>()) {
      final parentIdx = e['parent'] as int;
      final n = Node(e['name'] as String, parentIdx < 0 ? wrapper : joints[parentIdx]);
      final t = (e['t'] as List).cast<num>(), r = (e['r'] as List).cast<num>(), s = (e['s'] as List).cast<num>();
      n.position.setValues(t[0].toDouble(), t[1].toDouble(), t[2].toDouble());
      n.quaternion = Quaternion(r[0].toDouble(), r[1].toDouble(), r[2].toDouble(), r[3].toDouble());
      n.scale.setValues(s[0].toDouble(), s[1].toDouble(), s[2].toDouble());
      joints.add(n);
      byName[n.name] = n;
      ibm.add(e['ibm'] != null ? Matrix4.fromList((e['ibm'] as List).cast<num>().map((x) => x.toDouble()).toList()) : Matrix4.identity());
    }
    wrapper.updateWorldMatrix(kids: true);

    final textures = <String, PixelTexture>{};
    Future<PixelTexture> tex(String file) async {
      final cached = textures[file];
      if (cached != null) return cached;
      final codec = await ui.instantiateImageCodec(await read('$dir/$file'));
      final img = (await codec.getNextFrame()).image;
      final rgba = (await img.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!.buffer.asUint8List();
      img.dispose();
      return textures[file] = PixelTexture(img.width, img.height, Uint8List.fromList(rgba));
    }

    Float32List f32(int off, int count) => Float32List.fromList([for (var i = 0; i < count; i++) data.getFloat32(off + i * 4, Endian.little)]);
    Uint16List u16(int off, int count) => Uint16List.fromList([for (var i = 0; i < count; i++) data.getUint16(off + i * 2, Endian.little)]);

    final parts = <SkinnedPart>[];
    for (final m in (meta['meshes'] as List).cast<Map<String, dynamic>>()) {
      final v = m['vertices'] as int, n = m['indices'] as int;
      final geo = Geometry(f32(m['pos'] as int, v * 3), f32(m['nrm'] as int, v * 3), u16(m['idx'] as int, n), f32(m['uv'] as int, v * 2));
      final file = m['texture'] as String?;
      final mask = m['alphaMask'] == true;
      final mat = Material(
        m['color'] as String,
        roughness: (m['roughness'] as num).toDouble(),
        doubleSided: mask,
        alphaTest: mask,
        opaqueMap: file != null,
        flipV: false,
      );
      if (file != null) mat.map = await tex(file);
      parts.add(SkinnedPart(m['name'] as String, geo, u16(m['joints'] as int, v * 4), f32(m['weights'] as int, v * 4), mat, m['color'] as String));
    }
    final prof = jsonDecode(utf8.decode(await read('$dir/profile.json'))) as Map<String, dynamic>;
    final dims = Dims({for (final e in (prof['dims'] as Map).entries) e.key as String: (e.value as num).toDouble()});
    final lm = <String, List<double>>{
      for (final e in (prof['locations'] as Map).entries) e.key as String: (e.value as List).map((x) => (x as num).toDouble()).toList(),
    };
    return AvatarModel._(wrapper, joints, byName, ibm, parts, dims, lm);
  }
}
