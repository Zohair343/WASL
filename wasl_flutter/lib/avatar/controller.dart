// AARIZ controller: one rig + animator shared by every screen. Rendering is done
// by AvatarStage, which owns the camera; this module has no UI dependency.
import 'dart:async';
import 'dart:typed_data';
import 'dart:math' as math;

import '../engine/avatar/animator.dart';
import '../engine/scene.dart';
import '../engine/avatar/rig.dart';
import '../engine/avatar/timeline.dart';
import '../engine/avatar/pose_solver.dart' show useRigProfile;
import 'glb_model.dart';
import 'mesh.dart';
import 'renderer.dart';
import 'render_worker.dart';
import 'retarget.dart';

double _easeInOutCubic(double u) => u < 0.5 ? 4 * u * u * u : 1 - math.pow(-2 * u + 2, 3).toDouble() / 2;
double _easeOutCubic(double u) => 1 - math.pow(1 - u, 3).toDouble();
double _clamp01(double u) => u.clamp(0.0, 1.0).toDouble();

class Framing {
  const Framing(this.target, this.pos);
  final List<double> target, pos;
}

/// Camera framings: target point and camera position (metres, avatar faces +Z).
const framings = <String, Framing>{
  'upper': Framing([0, 1.36, 0.06], [0, 1.42, 1.9]),
  'close': Framing([0, 1.44, 0.1], [0, 1.48, 1.35]),
  'full': Framing([0, 1.0, 0], [0, 1.15, 3.6]),
  'hero': Framing([0, 0.9, 0], [0, 1.0, 3.6]),
  'greet': Framing([0, 1.2, 0.05], [0, 1.32, 2.85]),
  'home': Framing([0, 1.12, 0.05], [0, 1.26, 2.6]),
};

class _Entrance {
  _Entrance(this.duration, this.completer);
  double t = 0;
  final double duration;
  final Completer<void> completer;
}

class AvatarController {
  Rig? rig;
  Animator? animator;
  SoftRenderer? renderer;

  /// When a skinned character model is supplied it is what gets drawn; the procedural [rig] then only
  /// acts as the invisible "driver" that the IK solver and animator pose, and [retarget] copies that onto the model.
  AvatarModel? model;
  ModelRetarget? retarget;

  /// Optional background renderer for the skinned model (null on web / in tests: render synchronously).
  RenderWorker? worker;
  Float64List? _skin;

  /// Current skin matrices of the model (shared buffer, refilled on every call).
  Float64List skinMatrices() {
    _skin ??= Float64List(model!.joints.length * 16);
    model!.fillSkinMatrices(_skin!);
    return _skin!;
  }

  /// Synchronous render on the calling isolate (procedural rig, or the model when no worker is available).
  void renderSync(Camera cam, int w, int h) {
    if (model != null) model!.fillSkinMatrices(renderer!.jointMatrices);
    renderer!.render(cam, lights, w, h);
  }

  /// Vertical scale of the model relative to the procedural AARIZ rig (camera framings follow it).
  double _scale = 1.0;
  double _hipY = 0.98;

  /// How much taller the shown character is than the procedural AARIZ (1 for AARIZ).
  double get sizeFactor => model == null ? 1.0 : _scale;

  /// Camera framing [name], adapted to the character that is shown.
  Framing framing(String name) {
    final f = framings[name] ?? framings['upper']!;
    if (model == null) return f;
    double y(double v) => _hipY + (v - 0.98) * _scale;
    return Framing([f.target[0], y(f.target[1]), f.target[2] * _scale], [f.pos[0], y(f.pos[1]), f.target[2] * _scale + (f.pos[2] - f.target[2]) * _scale]);
  }

  final LightRig lights = LightRig.stage();
  final List<void Function(String, dynamic)> _listeners = [];
  _Entrance? _entrance;

  bool get ready => rig != null;

  /// Lazily build the scene the first time a stage needs it.
  void ensure(Map<String, String> look, {PixelTexture? emblem, AvatarModel? model, RenderWorker? worker}) {
    if (rig != null) return;
    if (model != null) {
      useRigProfile(model.dims, model.landmarks); // the driver adopts this character's proportions and landmarks
      this.model = model;
      this.worker = worker;
      _hipY = model.dims.hipY;
      final top = model.landmarks['top']?[1] ?? 2.0;
      _scale = (top - model.dims.hipY) / (1.74 - 0.98);
    }
    final r = buildAvatar(look: look, emblem: emblem);
    rig = r;
    animator = Animator(r);
    if (model != null) {
      retarget = ModelRetarget(r, model);
      renderer = SoftRenderer(null, skinParts: model.parts, jointCount: model.joints.length);
      retarget!.apply(animator!);
    } else {
      renderer = SoftRenderer(r.root);
    }
    animator!.on('state', (s) => _emit('state', s));
    animator!.on('segment', (s) => _emit('segment', s));
    animator!.on('time', (s) => _emit('time', s));
  }

  void Function() on(void Function(String, dynamic) fn) {
    _listeners.add(fn);
    return () => _listeners.remove(fn);
  }

  void _emit(String evt, dynamic v) {
    for (final f in List.of(_listeners)) {
      f(evt, v);
    }
  }

  void applySettings({required Map<String, String> avatarLook, required bool leftHanded, required bool reducedMotion, required double speed}) {
    if (rig == null) return;
    rig!.setLook(avatarLook);
    _tintModel(avatarLook);
    animator!.mirror = leftHanded;
    animator!.reducedMotion = reducedMotion;
    animator!.setSpeed(speed == 0 ? 1 : speed);
  }

  /// Skin / hair swatches on the skinned model: the chosen colour relative to the defaults tints the textures.
  void _tintModel(Map<String, String> look) {
    final m = model;
    if (m == null) return;
    List<double> ratio(String? chosen, String def) {
      if (chosen == null || chosen.toLowerCase() == def.toLowerCase()) return [1, 1, 1];
      final c = hexToLinear(chosen), d = hexToLinear(def);
      double r(double a, double b) => (a / math.max(b, 0.02)).clamp(0.15, 2.2).toDouble();
      return [r(c.x, d.x), r(c.y, d.y), r(c.z, d.z)];
    }

    final skin = ratio(look['skin'], defaultLook['skin']!);
    final hair = ratio(look['hair'], defaultLook['hair']!);
    final tints = {'Std_Skin_Head': skin, 'Std_Skin_Arm': skin, 'mat_hair_short_straight_Transparency': hair};
    for (final p in m.parts) {
      final t = tints[p.name];
      if (t != null) p.material.color.setValues(t[0], t[1], t[2]);
    }
    worker?.setTints(tints);
  }

  /// Compile and play items; nmm ranges are in token indices.
  Timeline? play(List<PlayItem> items, [List<NmmRange> nmm = const []]) {
    if (rig == null) return null;
    final playable = items.where((i) => i.def != null).toList();
    if (playable.isEmpty) {
      animator!.stop();
      return null;
    }
    final mapped = <NmmRange>[];
    for (final n in nmm) {
      final idx = <int>[];
      for (var i = 0; i < items.length; i++) {
        final tok = items[i].token ?? i;
        if (tok >= n.from && tok <= n.to) idx.add(i);
      }
      if (idx.isNotEmpty) mapped.add(NmmRange(n.type, idx.first, idx.last));
    }
    final tl = compileTimeline(items, nmm: mapped);
    animator!.load(tl);
    return tl;
  }

  // ---- entrance: face away -> 180° turn (head leads) -> small step forward
  void prepareEntrance() {
    if (rig == null) return;
    _entrance = null;
    rig!.root.setEuler(0, math.pi, 0);
    rig!.root.position.setValues(0, 0, -0.22);
  }

  Future<void> entrance({double duration = 2.0, bool reduced = false}) {
    if (rig == null) return Future.value();
    if (reduced) {
      finishEntrance();
      return Future.value();
    }
    if (_entranceRotationY().abs() < 1e-3) prepareEntrance();
    final c = Completer<void>();
    _entrance = _Entrance(duration, c);
    return c.future;
  }

  double _entranceRotationY() => rig!.root.quaternion.y.abs() > 1e-6 ? 1.0 : 0.0;

  void finishEntrance() {
    if (rig == null) return;
    final e = _entrance;
    _entrance = null;
    rig!.root.setEuler(0, 0, 0);
    rig!.root.position.setValues(0, 0, 0);
    rig!.root.updateWorldMatrix(kids: true);
    if (e != null && !e.completer.isCompleted) e.completer.complete();
  }

  /// Advance animation by dt seconds. Called once per frame by the active stage.
  void tick(double dt) {
    if (rig == null) return;
    var lead = 0.0;
    final e = _entrance;
    if (e != null) {
      e.t += dt;
      final u = _clamp01(e.t / e.duration);
      final turn = _easeInOutCubic(_clamp01(u / 0.8));
      final step = _easeOutCubic(_clamp01((u - 0.45) / 0.55));
      final root = rig!.root;
      root.setEuler(0, math.pi * (1 - turn), 0);
      root.position.z = -0.22 * (1 - step);
      root.position.y = -0.012 * math.sin(math.pi * _clamp01((u - 0.45) / 0.55));
      lead = -0.45 * math.sin(math.pi * turn);
      if (u >= 1) finishEntrance();
    }
    animator!.update(dt);
    if (lead != 0) {
      // head leads the turn: add yaw on top of the animator's head pose
      final head = rig!.joints['head']!;
      final e = eulerFromQuat(head.quaternion);
      head.setEuler(e[0], e[1] + lead, e[2]);
    }
    rig!.root.updateWorldMatrix(kids: true);
    retarget?.apply(animator!);
  }
}

final AvatarController avatar = AvatarController();
