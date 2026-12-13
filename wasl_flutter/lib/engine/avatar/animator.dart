// Animator: samples a compiled timeline, blends it with an idle layer and with
// pose snapshots (for smooth stop/interrupt), and drives the rig through the
// PoseSolver. Exposes play, pause, resume, replay a single sign, speed.
import 'dart:math' as math;

import 'package:vector_math/vector_math_64.dart';

import 'pose_solver.dart';
import 'rig.dart';
import 'timeline.dart';

class HandPose {
  HandPose(this.wrist, this.quat, this.angles, this.elbow);
  Vector3 wrist;
  Quaternion quat;
  List<double> angles;
  double elbow;
  HandPose clone() => HandPose(wrist.clone(), quat.clone(), List.of(angles), elbow);
}

class AnimState {
  AnimState({
    required this.hasTimeline,
    required this.playing,
    required this.time,
    required this.duration,
    required this.speed,
    required this.segment,
    this.range,
  });
  final bool hasTimeline, playing;
  final double time, duration, speed;
  final int segment;
  final List<double>? range;
}

Quaternion slerpQ(Quaternion a, Quaternion b, double t) {
  var cosHalf = a.w * b.w + a.x * b.x + a.y * b.y + a.z * b.z;
  var bx = b.x, by = b.y, bz = b.z, bw = b.w;
  if (cosHalf < 0) {
    bx = -bx;
    by = -by;
    bz = -bz;
    bw = -bw;
    cosHalf = -cosHalf;
  }
  if (cosHalf >= 1.0) return a.clone();
  final sinHalf = math.sqrt(1 - cosHalf * cosHalf);
  if (sinHalf.abs() < 0.001) {
    return Quaternion(a.x * 0.5 + bx * 0.5, a.y * 0.5 + by * 0.5, a.z * 0.5 + bz * 0.5, a.w * 0.5 + bw * 0.5)..normalize();
  }
  final half = math.atan2(sinHalf, cosHalf);
  final r1 = math.sin((1 - t) * half) / sinHalf;
  final r2 = math.sin(t * half) / sinHalf;
  return Quaternion(a.x * r1 + bx * r2, a.y * r1 + by * r2, a.z * r1 + bz * r2, a.w * r1 + bw * r2);
}

Vector3 _catmull(Vector3 p0, Vector3 p1, Vector3 p2, Vector3 p3, double u) {
  final u2 = u * u, u3 = u2 * u;
  double c(double a, double b, double cc, double d) => 0.5 * (2 * b + (-a + cc) * u + (2 * a - 5 * b + 4 * cc - d) * u2 + (-a + 3 * b - 3 * cc + d) * u3);
  return Vector3(c(p0.x, p1.x, p2.x, p3.x), c(p0.y, p1.y, p2.y, p3.y), c(p0.z, p1.z, p2.z, p3.z));
}

List<double> _lerpArr(List<double> a, List<double> b, double u) => List.generate(a.length, (i) => a[i] + (b[i] - a[i]) * u);

Map<String, double> _mouthOf(String? name) => mouths[name] ?? mouths['neutral']!;

class AnimBlend {
  AnimBlend(this.dur, this.from);
  final double dur;
  double t = 0;
  final Map<String, dynamic> from; // 'R','L' -> HandPose ; 'face' -> Face
}

class Animator {
  Animator(this.rig, {math.Random? random}) : solver = PoseSolver(rig), _rng = random ?? math.Random() {
    idleTime = _rng.nextDouble() * 10;
    currentPose = _restPose();
    update(0);
  }

  final Rig rig;
  final PoseSolver solver;
  final math.Random _rng;
  Timeline? timeline;
  double time = 0;
  bool playing = false;
  double speed = 1;
  List<double>? range;
  late double idleTime;
  bool reducedMotion = false;
  final Map<String, List<void Function(dynamic)>> _listeners = {};
  AnimBlend? blend;
  int lastSegment = -1;
  double nextBlink = 2;
  double blinkT = -1;
  List<double> gaze = [0, 0];
  List<double> gazeTarget = [0, 0];
  double nextSaccade = 1;
  late Map<String, dynamic> currentPose;

  void Function() on(String evt, void Function(dynamic) fn) {
    (_listeners[evt] ??= []).add(fn);
    return () => _listeners[evt]?.remove(fn);
  }

  void _emit(String evt, dynamic data) {
    for (final f in List.of(_listeners[evt] ?? const [])) {
      f(data);
    }
  }

  set mirror(bool v) => solver.mirror = v;
  bool get mirror => solver.mirror;

  void load(Timeline tl, {bool autoplay = true}) {
    _snapshotBlend(0.2);
    timeline = tl;
    time = 0;
    range = null;
    lastSegment = -1;
    playing = autoplay;
    _emit('state', state());
  }

  void play() {
    if (timeline == null) return;
    if (time >= timeline!.duration) {
      time = 0;
      _snapshotBlend(0.2);
    }
    playing = true;
    _emit('state', state());
  }

  void pause() {
    playing = false;
    _emit('state', state());
  }

  void toggle() => playing ? pause() : play();

  void replay() {
    if (timeline == null) return;
    _snapshotBlend(0.2);
    range = null;
    time = 0;
    lastSegment = -1;
    playing = true;
    _emit('state', state());
  }

  /// Replay only one segment (sign) of the timeline.
  void playSegment(int i) {
    final tl = timeline;
    if (tl == null || i < 0 || i >= tl.segments.length) return;
    final seg = tl.segments[i];
    _snapshotBlend(0.25);
    range = [math.max(0.0, seg.start - 0.12), math.min(tl.duration, seg.end + 0.05)];
    time = range![0];
    playing = true;
    _emit('state', state());
  }

  void stop() {
    _snapshotBlend(0.45);
    timeline = null;
    playing = false;
    range = null;
    time = 0;
    _emit('state', state());
  }

  void setSpeed(double s) {
    speed = s.clamp(0.25, 2.0).toDouble();
    _emit('state', state());
  }

  AnimState state() {
    final tl = timeline;
    return AnimState(
      hasTimeline: tl != null,
      playing: playing,
      time: time,
      duration: tl?.duration ?? 0,
      speed: speed,
      segment: tl != null ? segmentAt(tl.segments, time) : -1,
      range: range,
    );
  }

  void _snapshotBlend(double dur) {
    final p = currentPose;
    blend = AnimBlend(dur, {'R': (p['R'] as HandPose).clone(), 'L': (p['L'] as HandPose).clone(), 'face': (p['face'] as Face).copy()});
  }

  Map<String, dynamic> _restPose() {
    final out = <String, dynamic>{};
    for (final logical in ['R', 'L']) {
      final side = solver.physical(logical);
      final r = solver.resolveHand(restSpec, side);
      out[logical] = HandPose(r.wrist, r.quat, List.of(r.angles), 0);
    }
    out['face'] = neutralFace();
    return out;
  }

  HandPose _sampleHand(List<Key> track, double t, String logical) {
    final side = solver.physical(logical);
    final i = findKey(track, t);
    final k1 = track[i], k2 = track[math.min(i + 1, track.length - 1)];
    final k0 = track[math.max(i - 1, 0)], k3 = track[math.min(i + 2, track.length - 1)];
    final span = k2.t - k1.t;
    final raw = span > 1e-6 ? ((t - k1.t) / span).clamp(0.0, 1.0).toDouble() : 1.0;
    final u = easeCurve(k2.ease, raw);
    final r1 = solver.resolveHand(k1.v, side), r2 = solver.resolveHand(k2.v, side);
    final r0 = identical(k0, k1) ? r1 : solver.resolveHand(k0.v, side);
    final r3 = identical(k3, k2) ? r2 : solver.resolveHand(k3.v, side);
    final p0 = k1.ease == 'linear' ? r0.wrist : r1.wrist;
    final p3 = k3.ease == 'linear' && !identical(k3, k2) ? r3.wrist : r2.wrist;
    final wrist = _catmull(p0, r1.wrist, r2.wrist, p3, u);
    final quat = slerpQ(r1.quat, r2.quat, u);
    final angles = _lerpArr(r1.angles, r2.angles, u);
    return HandPose(wrist, quat, angles, r1.elbow + (r2.elbow - r1.elbow) * u);
  }

  Face _sampleFace(List<Key> track, double t) {
    final i = findKey(track, t);
    final a = track[i].v;
    final bk = track[math.min(i + 1, track.length - 1)];
    final b = bk.v;
    final span = bk.t - track[i].t;
    final u = easeCurve('inout', span > 1e-6 ? ((t - track[i].t) / span).clamp(0.0, 1.0).toDouble() : 1.0);
    final ma = _mouthOf(a['mouth'] as String?), mb = _mouthOf(b['mouth'] as String?);
    final mouth = <String, double>{for (final k in ma.keys) k: ma[k]! + (mb[k]! - ma[k]!) * u};
    double num_(dynamic v) => ((v ?? 0) as num).toDouble();
    final ah = (a['head'] as List).map((e) => (e as num).toDouble()).toList();
    final bh = (b['head'] as List).map((e) => (e as num).toDouble()).toList();
    return Face(
      brows: num_(a['brows']) + (num_(b['brows']) - num_(a['brows'])) * u,
      mouth: mouth,
      head: List.generate(3, (j) => ah[j] + (bh[j] - ah[j]) * u),
      squint: num_(a['squint']) + (num_(b['squint']) - num_(a['squint'])) * u,
    );
  }

  /// Advance time by dt seconds (wall clock) and pose the rig.
  void update(double dt) {
    final J = rig.joints;
    idleTime += dt;
    blend?.t += dt;
    final tl = timeline;

    if (tl != null) {
      if (playing) {
        time += dt * speed;
        final end = range != null ? range![1] : tl.duration;
        if (time >= end) {
          time = end;
          playing = false;
          final wasRange = range != null;
          range = null;
          _emit('state', state());
          _emit('ended', wasRange);
          if (wasRange) {
            _snapshotBlend(0.4);
            time = tl.duration;
          }
        }
      }
      final seg = segmentAt(tl.segments, time);
      if (seg != lastSegment) {
        lastSegment = seg;
        _emit('segment', seg);
      }
      _emit('time', time);
    }

    // body idle layer
    final it = idleTime;
    final amp = reducedMotion ? 0.3 : 1.0;
    J['chest']!.setEuler(math.sin(it * 2 * math.pi * 0.22) * 0.012 * amp, 0, 0);
    J['spine']!.setEuler(0, math.sin(it * 0.23) * 0.015 * amp, math.sin(it * 0.37) * 0.012 * amp);
    J['hips']!.position.x = math.sin(it * 0.37) * 0.004 * amp;
    rig.root.updateWorldMatrix(kids: true);

    // hands: non-dominant first (the dominant hand may refer to it)
    final pose = <String, dynamic>{};
    final bl = blend;
    final blendU = bl != null ? easeCurve('inout', math.min(1.0, bl.t / bl.dur)) : 1.0;
    for (final logical in ['L', 'R']) {
      HandPose h;
      if (tl != null) {
        h = _sampleHand(tl.tracks[logical]!, time, logical);
      } else {
        final side = solver.physical(logical);
        final r = solver.resolveHand(restSpec, side);
        h = HandPose(r.wrist.clone(), r.quat.clone(), List.of(r.angles), 0);
        h.wrist.z += math.sin(it * 0.8 + (logical == 'R' ? 0 : 1.7)) * 0.006 * amp;
      }
      if (bl != null && blendU < 1) {
        final f = bl.from[logical] as HandPose;
        h.wrist = f.wrist + (h.wrist - f.wrist) * blendU;
        h.quat = slerpQ(f.quat, h.quat, blendU);
        h.angles = _lerpArr(f.angles, h.angles, blendU);
      }
      solver.setHand(solver.physical(logical), h.wrist, h.quat, h.angles, h.elbow);
      pose[logical] = h;
    }

    // face
    final face = tl != null ? _sampleFace(tl.tracks['face']!, time) : neutralFace();
    if (tl != null) {
      final o = overlayAt(tl.overlays, time);
      face.brows += o.yn * 0.95 - o.wh * 0.9;
      face.brows = face.brows.clamp(-1.0, 1.0).toDouble();
      face.head[0] += o.yn * 6 - o.wh * 2;
      face.head[2] += o.wh * 5;
      face.squint += o.wh * 0.6;
      if (o.neg > 0) face.head[1] += math.sin(o.negPhase * 2 * math.pi * 2.2) * 11 * o.neg;
    }
    if (bl != null && blendU < 1) {
      final f = bl.from['face'] as Face;
      face.brows = f.brows + (face.brows - f.brows) * blendU;
      face.head = List.generate(3, (j) => f.head[j] + (face.head[j] - f.head[j]) * blendU);
      for (final k in face.mouth.keys.toList()) {
        face.mouth[k] = f.mouth[k]! + (face.mouth[k]! - f.mouth[k]!) * blendU;
      }
    }
    _idleFace(face, dt, amp);
    applyFace(rig, face);
    pose['face'] = face;

    if (bl != null && bl.t >= bl.dur) blend = null;
    currentPose = pose;
    rig.root.updateWorldMatrix(kids: true);
  }

  void _idleFace(Face face, double dt, double amp) {
    nextBlink -= dt;
    if (nextBlink <= 0 && blinkT < 0) {
      blinkT = 0;
      nextBlink = 2.2 + _rng.nextDouble() * 3.5;
    }
    if (blinkT >= 0) {
      blinkT += dt;
      const d = 0.16;
      face.blink = math.max(face.blink, blinkT < d / 2 ? blinkT / (d / 2) : math.max(0.0, 1 - (blinkT - d / 2) / (d / 2)));
      if (blinkT > d) blinkT = -1;
    }
    nextSaccade -= dt;
    if (nextSaccade <= 0) {
      nextSaccade = 0.8 + _rng.nextDouble() * 2.5;
      gazeTarget = [(_rng.nextDouble() - 0.5) * 0.12 * amp, (_rng.nextDouble() - 0.5) * 0.06 * amp];
    }
    final k = math.min(1.0, dt * 18);
    gaze[0] += (gazeTarget[0] - gaze[0]) * k;
    gaze[1] += (gazeTarget[1] - gaze[1]) * k;
    face.gaze = [face.gaze[0] + gaze[0], face.gaze[1] + gaze[1]];
    final it = idleTime;
    face.head[0] += math.sin(it * 0.53) * 1.2 * amp;
    face.head[1] += math.sin(it * 0.31 + 1) * 1.5 * amp;
    face.head[2] += math.sin(it * 0.41 + 2) * 0.8 * amp;
  }
}
