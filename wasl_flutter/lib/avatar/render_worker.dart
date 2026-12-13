// Renders the skinned character on a background isolate so the UI thread only has to pose the
// skeleton (< 1 ms) and paint the finished image. Not available on web (no isolates): there the
// stage falls back to rendering synchronously.
import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:vector_math/vector_math_64.dart';

import 'glb_model.dart';
import 'mesh.dart';
import 'renderer.dart';

class RenderedFrame {
  RenderedFrame(this.width, this.height, this.pixels, this.ms);
  final int width, height;
  final Uint8List pixels; // RGBA8888, transparent background
  final double ms;
}

class RenderWorker {
  RenderWorker._(this._isolate, this._send, this._rx);
  final Isolate _isolate;
  final SendPort _send;
  final ReceivePort _rx;
  final Map<int, Completer<RenderedFrame>> _pending = {};
  int _next = 1;

  /// Spawns the worker and ships the model's geometry/textures to it once.
  static Future<RenderWorker> spawn(AvatarModel model) async {
    final boot = ReceivePort();
    final isolate = await Isolate.spawn(_workerMain, boot.sendPort);
    final it = StreamIterator<dynamic>(boot);
    await it.moveNext();
    final send = it.current as SendPort;
    final rx = ReceivePort();
    final textures = <PixelTexture>[];
    final parts = <Map<String, Object?>>[];
    for (final p in model.parts) {
      int? ti;
      final tex = p.material.map;
      if (tex != null) {
        ti = textures.indexOf(tex);
        if (ti < 0) {
          textures.add(tex);
          ti = textures.length - 1;
        }
      }
      parts.add({
        'name': p.name,
        'pos': p.geometry.positions,
        'nrm': p.geometry.normals,
        'uv': p.geometry.uvs,
        'idx': p.geometry.indices,
        'joints': p.joints,
        'weights': p.weights,
        'color': p.colorHex,
        'rough': p.material.roughness,
        'alphaTest': p.material.alphaTest,
        'opaqueMap': p.material.opaqueMap,
        'flipV': p.material.flipV,
        'doubleSided': p.material.doubleSided,
        'tex': ti,
      });
    }
    send.send({
      'init': true,
      'reply': rx.sendPort,
      'jointCount': model.joints.length,
      'parts': parts,
      'textures': [
        for (final t in textures) {'w': t.width, 'h': t.height, 'rgba': t.rgba},
      ],
    });
    final w = RenderWorker._(isolate, send, rx);
    rx.listen(w._onMessage);
    await it.cancel();
    boot.close();
    return w;
  }

  void _onMessage(dynamic m) {
    final map = m as Map;
    final c = _pending.remove(map['id'] as int);
    if (c == null) return;
    final bytes = (map['pixels'] as TransferableTypedData).materialize().asUint8List();
    c.complete(RenderedFrame(map['w'] as int, map['h'] as int, bytes, (map['ms'] as num).toDouble()));
  }

  /// Renders one frame with the given skin matrices and camera.
  Future<RenderedFrame> render(Float64List jointMatrices, Camera cam, int w, int h) {
    final id = _next++;
    final c = Completer<RenderedFrame>();
    _pending[id] = c;
    _send.send({
      'id': id,
      'w': w,
      'h': h,
      'joints': TransferableTypedData.fromList([jointMatrices.buffer.asUint8List(jointMatrices.offsetInBytes, jointMatrices.lengthInBytes)]),
      'cam': [cam.position.x, cam.position.y, cam.position.z, cam.target.x, cam.target.y, cam.target.z, cam.fovDeg],
    });
    return c.future;
  }

  /// Multiplies the base colour of the named parts (used for the skin / hair swatches).
  void setTints(Map<String, List<double>> tints) => _send.send({'tints': tints});

  void dispose() {
    _isolate.kill(priority: Isolate.immediate);
    _rx.close();
    for (final c in _pending.values) {
      c.completeError(StateError('render worker disposed'));
    }
    _pending.clear();
  }
}

void _workerMain(SendPort boot) {
  final port = ReceivePort();
  boot.send(port.sendPort);
  SoftRenderer? renderer;
  SendPort? reply;
  final light = LightRig.stage();
  final byName = <String, Material>{};
  port.listen((dynamic m) {
    final msg = m as Map;
    if (msg['tints'] != null) {
      (msg['tints'] as Map).forEach((k, v) {
        final c = (v as List).map((e) => (e as num).toDouble()).toList();
        byName[k as String]?.color.setValues(c[0], c[1], c[2]);
      });
      return;
    }
    if (msg['init'] == true) {
      reply = msg['reply'] as SendPort;
      final textures = [for (final t in (msg['textures'] as List)) PixelTexture((t as Map)['w'] as int, t['h'] as int, t['rgba'] as Uint8List)];
      final parts = <SkinnedPart>[];
      for (final raw in (msg['parts'] as List)) {
        raw as Map;
        final geo = Geometry(raw['pos'] as Float32List, raw['nrm'] as Float32List, raw['idx'] as Uint16List, raw['uv'] as Float32List?);
        final mat = Material(
          raw['color'] as String,
          roughness: (raw['rough'] as num).toDouble(),
          doubleSided: raw['doubleSided'] as bool,
          alphaTest: raw['alphaTest'] as bool,
          opaqueMap: raw['opaqueMap'] as bool,
          flipV: raw['flipV'] as bool,
        );
        final ti = raw['tex'] as int?;
        if (ti != null) mat.map = textures[ti];
        byName[raw['name'] as String] = mat;
        parts.add(SkinnedPart(raw['name'] as String, geo, raw['joints'] as Uint16List, raw['weights'] as Float32List, mat, raw['color'] as String));
      }
      renderer = SoftRenderer(null, skinParts: parts, jointCount: msg['jointCount'] as int);
      return;
    }
    final r = renderer;
    if (r == null) return;
    final jm = (msg['joints'] as TransferableTypedData).materialize().asFloat64List();
    r.jointMatrices.setAll(0, jm);
    final c = msg['cam'] as List;
    final cam = Camera()
      ..position = Vector3((c[0] as num).toDouble(), (c[1] as num).toDouble(), (c[2] as num).toDouble())
      ..target = Vector3((c[3] as num).toDouble(), (c[4] as num).toDouble(), (c[5] as num).toDouble())
      ..fovDeg = (c[6] as num).toDouble();
    final sw = Stopwatch()..start();
    r.render(cam, light, msg['w'] as int, msg['h'] as int);
    final out = TransferableTypedData.fromList([Uint8List.fromList(r.pixels)]);
    reply!.send({'id': msg['id'], 'w': r.width, 'h': r.height, 'pixels': out, 'ms': sw.elapsedMicroseconds / 1000});
  });
}
