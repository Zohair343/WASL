// AOT benchmark of the software renderer: dart compile exe tool/bench.dart
import 'dart:convert';
import 'dart:io';

import 'package:wasl/avatar/renderer.dart';
import 'package:wasl/engine/avatar/animator.dart';
import 'package:wasl/engine/avatar/rig.dart';
import 'package:wasl/engine/avatar/timeline.dart';
import 'package:wasl/engine/signs/sign_library.dart';

void main(List<String> args) {
  final w = int.parse(args.isNotEmpty ? args[0] : '540'), h = int.parse(args.length > 1 ? args[1] : '600');
  final lib = SignLibrary()..loadPack(jsonDecode(File('assets/data/ase-demo.json').readAsStringSync()) as Map<String, dynamic>);
  final rig = buildAvatar();
  final anim = Animator(rig);
  final r = SoftRenderer(rig.root);
  final cam = Camera()
    ..position = Orbit.fromPose([0, 1.42, 1.9], [0, 1.36, 0.06]).position()
    ..target.setValues(0, 1.36, 0.06);
  anim.load(compileTimeline([PlayItem(kind: 'sign', def: lib.get('HELLO'), label: 'HELLO')]));
  final rigL = LightRig.stage();
  for (var i = 0; i < 5; i++) {
    anim.update(1 / 60);
    r.render(cam, rigL, w, h);
  }
  final sa = Stopwatch()..start();
  const n = 60;
  for (var i = 0; i < n; i++) {
    anim.update(1 / 60);
  }
  final animMs = sa.elapsedMicroseconds / n / 1000;
  final sr = Stopwatch()..start();
  for (var i = 0; i < n; i++) {
    r.render(cam, rigL, w, h);
  }
  print(
    '${w}x$h  animator update: ${animMs.toStringAsFixed(2)} ms   render: ${(sr.elapsedMicroseconds / n / 1000).toStringAsFixed(2)} ms   tris ${r.triangleCount}  (last frame: transform ${r.msTransform.toStringAsFixed(1)} raster ${r.msRaster.toStringAsFixed(1)} shade ${r.msShade.toStringAsFixed(1)})',
  );
}
