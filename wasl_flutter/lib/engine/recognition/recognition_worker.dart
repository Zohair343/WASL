// Background isolate that runs everything expensive so the UI isolate never does:
//   camera frame -> upright RGB -> MediaPipe Holistic Landmarker (original holistic_landmarker.task, VIDEO mode)
//   -> raw landmark vector -> sign start/end detection -> on-device classifier -> top-3 glosses.
// It processes ONE frame at a time (the main isolate only sends the newest frame when this one is idle), which
// is the same "always process the newest frame" behaviour as CameraReader in sign_pipeline.py.
//
// A fresh landmarker is used for every capture session (as the Python extractor is created per video, so
// tracking state never leaks between sessions); a spare is created and warmed up in the background after
// each session so the next Start does not wait for model loading.
import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:mediapipe_vision/mediapipe_vision.dart';

import 'features.dart';
import 'frame_convert.dart';
import 'sign_model.dart';
import 'sign_segmenter.dart';

// ---------------------------------------------------------------- protocol (main -> worker)
class WorkerInit {
  WorkerInit({required this.reply, required this.task, required this.weights, required this.manifestJson, required this.configJson});
  final SendPort reply;
  final TransferableTypedData task, weights;
  final String manifestJson, configJson;
}

class StartSession {
  StartSession(this.id);
  final int id;
}

class StopSession {
  StopSession(this.id);
  final int id;
}

class FrameMsg {
  FrameMsg({required this.session, required this.format, required this.width, required this.height, required this.planes, required this.rotation, required this.mirror});
  final int session, width, height, rotation;
  final bool mirror;
  final FramePixelFormat format;
  final List<FramePlaneMsg> planes;
}

class FramePlaneMsg {
  FramePlaneMsg(this.data, this.bytesPerRow, this.bytesPerPixel);
  final TransferableTypedData data;
  final int bytesPerRow, bytesPerPixel;
}

class DisposeWorker {}

// ---------------------------------------------------------------- protocol (worker -> main)
class WorkerReady {
  WorkerReady(this.port, this.loadMs);
  final SendPort port;
  final int loadMs;
}

class WorkerError {
  WorkerError(this.message, {this.session});
  final String message;
  final int? session;
}

class SessionStarted {
  SessionStarted(this.id);
  final int id;
}

class SessionStopped {
  SessionStopped(this.id);
  final int id;
}

class FrameResult {
  FrameResult({
    required this.session,
    required this.clock,
    required this.signing,
    required this.convertUs,
    required this.landmarkUs,
    required this.logicUs,
    this.outcomeKind,
    this.top3 = const [],
    this.segmentFrames = 0,
    this.poseSeen = false,
    this.handsSeen = 0,
  });
  final bool poseSeen;
  final int handsSeen; // 0, 1 or 2 hands detected in this frame
  final int session;
  final double clock; // seconds since the session started
  final bool signing;
  final int convertUs, landmarkUs, logicUs;
  final int? outcomeKind; // SegmentKind.index or null
  final List<List<Object>> top3; // [[gloss, confidence], ...]
  final int segmentFrames;
}

// ---------------------------------------------------------------- worker
const _tsWarmup = 0;

Future<void> recognitionWorkerMain(WorkerInit init) async {
  final sw0 = Stopwatch()..start();
  final rp = ReceivePort();
  final cfg = jsonDecode(init.configJson) as Map<String, dynamic>;
  final glosses = (cfg['glosses'] as List).cast<String>();
  final seqLen = cfg['seq_len'] as int;
  late final SignModel model;
  late final Uint8List taskBytes;
  late final HolisticLandmarkerOptions options;
  HolisticLandmarker? spare;
  try {
    model = SignModel.fromAssets(init.weights.materialize().asUint8List(), init.manifestJson);
    if (model.seqLen != seqLen || model.classes != glosses.length) {
      throw StateError('model/config mismatch (seq ${model.seqLen}/$seqLen, classes ${model.classes}/${glosses.length})');
    }
    taskBytes = init.task.materialize().asUint8List();
    // Same settings as HolisticExtractor("tasks") in sign_pipeline.py: VIDEO mode, pose detection 0.5,
    // hand landmarks 0.5 (hand_conf default); every other option is the MediaPipe default in both.
    options = HolisticLandmarkerOptions(
      modelBytes: taskBytes,
      runningMode: RunningMode.video,
      minPoseDetectionConfidence: 0.5,
      minHandLandmarksConfidence: 0.5,
    );
    model.predict(Float32List(seqLen * model.featureDim)); // warm-up (as predict(zeros) in live_llm.py)
  } catch (e) {
    init.reply.send(WorkerError('init: $e'));
    return;
  }

  Future<HolisticLandmarker> createLandmarker() async {
    final lm = await HolisticLandmarker.create(options);
    // First-run graph initialisation happens here instead of on the first real frame.
    final blank = Uint8List(192 * 192 * 3);
    await lm.detectForVideo(
      VisionImage.fromPixels(pixels: blank, width: 192, height: 192, format: VisionPixelFormat.rgb),
      timestampMilliseconds: _tsWarmup,
    );
    return lm;
  }

  try {
    spare = await createLandmarker();
  } catch (e) {
    init.reply.send(WorkerError('landmarker: $e'));
    return;
  }
  init.reply.send(WorkerReady(rp.sendPort, sw0.elapsedMilliseconds));

  HolisticLandmarker? lm;
  SignSegmenter? segmenter;
  Stopwatch? clock;
  var lastTs = _tsWarmup;
  var session = -1;

  Future<void> endSession() async {
    final old = lm;
    lm = null;
    segmenter = null;
    clock = null;
    session = -1;
    try {
      await old?.dispose();
    } catch (_) {}
  }

  void ack(int sessionId) => init.reply.send(FrameResult(session: sessionId, clock: 0, signing: false, convertUs: 0, landmarkUs: 0, logicUs: 0, outcomeKind: -1));

  // Pipeline: a frame is converted to RGB the moment it arrives (this isolate is idle while MediaPipe, which runs in
  // its own isolate, works on the previous frame), then waits in `slot`. When MediaPipe is free it takes the NEWEST
  // converted frame; an older one that was never picked up is dropped (acknowledged so the sender keeps counting).
  _Ready? slot;
  Completer<void>? idle; // non-null while a detection loop is running

  Future<void> detectLoop() async {
    if (idle != null) return;
    final done = idle = Completer<void>();
    try {
      while (slot != null) {
        final c = slot!;
        slot = null;
        if (c.session != session || lm == null) {
          ack(c.session);
          continue;
        }
        try {
          final frame = c.frame;
          final now = clock!.elapsedMicroseconds / 1e6; // taken just before MediaPipe, like perf_counter() in live_llm.py
          final ts = now * 1000.0;
          final tsInt = ts.toInt() > lastTs + 1 ? ts.toInt() : lastTs + 1; // must strictly increase
          lastTs = tsInt;
          final t1 = Stopwatch()..start();
          final res = await lm!.detectForVideo(
            VisionImage.fromPixels(pixels: frame.rgb, width: frame.width, height: frame.height, format: VisionPixelFormat.rgb),
            timestampMilliseconds: tsInt,
          );
          final landmarkUs = t1.elapsedMicroseconds;
          if (c.session != session || segmenter == null) {
            ack(c.session); // stopped while MediaPipe was busy
            continue;
          }
          final t2 = Stopwatch()..start();
          final raw = landmarksToRaw(res);
          final out = segmenter!.process(raw, frame.aspect, now);
          init.reply.send(
            FrameResult(
              session: c.session,
              clock: ts / 1000.0,
              signing: segmenter!.signing,
              convertUs: c.convertUs,
              landmarkUs: landmarkUs,
              logicUs: t2.elapsedMicroseconds,
              outcomeKind: out?.kind.index,
              top3: [
                if (out != null) for (final g in out.top3) [g.gloss, g.confidence],
              ],
              segmentFrames: out?.frames ?? 0,
              poseSeen: res.poseLandmarks.isNotEmpty,
              handsSeen: (res.leftHandLandmarks.isNotEmpty ? 1 : 0) + (res.rightHandLandmarks.isNotEmpty ? 1 : 0),
            ),
          );
        } catch (e, st) {
          init.reply.send(WorkerError('$e\n$st', session: session));
          ack(c.session);
        }
      }
    } finally {
      idle = null;
      done.complete();
    }
  }

  // control messages (start / stop / dispose) run one at a time, after any running detection
  var control = Future<void>.value();

  Future<void> handleControl(Object? msg) async {
    try {
      if (msg is StartSession) {
        final waiting = slot;
        slot = null;
        if (waiting != null) ack(waiting.session);
        await idle?.future;
        await endSession();
        lm = spare ?? await createLandmarker();
        spare = null;
        lastTs = _tsWarmup;
        session = msg.id;
        segmenter = SignSegmenter(
          glosses: glosses,
          classify: model.predict,
          seqLen: seqLen,
          restLevel: (cfg['rest_level'] as num?)?.toDouble() ?? restLevelDefault,
          maxSignSeconds: (cfg['max_sign_seconds'] as num?)?.toDouble() ?? 4.0,
          trimMode: (cfg['trim_mode'] as String?) ?? 'hands',
        );
        clock = Stopwatch()..start();
        init.reply.send(SessionStarted(msg.id));
      } else if (msg is StopSession) {
        if (msg.id == session) {
          session = -1; // queued / in-flight frames of this session are now discarded
          final waiting = slot;
          slot = null;
          if (waiting != null) ack(waiting.session);
          await idle?.future;
          await endSession();
        }
        init.reply.send(SessionStopped(msg.id));
        spare ??= await createLandmarker(); // next session starts instantly
      } else if (msg is DisposeWorker) {
        session = -1;
        slot = null;
        await idle?.future;
        await endSession();
        try {
          await spare?.dispose();
        } catch (_) {}
        spare = null;
        rp.close();
      }
    } catch (e, st) {
      init.reply.send(WorkerError('$e\n$st', session: session));
    }
  }

  rp.listen((msg) {
    if (msg is FrameMsg) {
      if (msg.session != session || lm == null) {
        ack(msg.session);
        return;
      }
      try {
        final t0 = Stopwatch()..start();
        var frame = convertFrame(
          format: msg.format,
          width: msg.width,
          height: msg.height,
          planes: [for (final p in msg.planes) RawFramePlane(p.data.materialize().asUint8List(), p.bytesPerRow, p.bytesPerPixel)],
          rotation: msg.rotation,
          mirror: msg.mirror,
        );
        frame = resizeFrame(frame);
        final old = slot;
        if (old != null) ack(old.session); // a newer frame replaces one MediaPipe never got to
        slot = _Ready(msg.session, frame, t0.elapsedMicroseconds);
        unawaited(detectLoop());
      } catch (e, st) {
        init.reply.send(WorkerError('$e\n$st', session: session));
        ack(msg.session);
      }
    } else {
      control = control.then((_) => handleControl(msg));
    }
  });
}

class _Ready {
  _Ready(this.session, this.frame, this.convertUs);
  final int session, convertUs;
  final RgbFrame frame;
}

/// landmarks_to_raw() of sign_pipeline.py: pose 33 x (x,y,z,visibility), hands 21 x (x,y,z); an absent
/// body part stays all-zero. The face block is left zero: the shipped model has use_face=false and no
/// signing/feature function reads it.
Float32List landmarksToRaw(HolisticLandmarkerResult r) {
  final out = Float32List(rawDim);
  final pose = r.poseLandmarks;
  if (pose.isNotEmpty) {
    for (var i = 0; i < pose.length && i < 33; i++) {
      final p = pose[i];
      out[i * 4] = p.x;
      out[i * 4 + 1] = p.y;
      out[i * 4 + 2] = p.z;
      out[i * 4 + 3] = p.visibility ?? 0.0;
    }
  }
  void hand(List<NormalizedLandmark> h, int start) {
    for (var i = 0; i < h.length && i < 21; i++) {
      out[start + i * 3] = h[i].x;
      out[start + i * 3 + 1] = h[i].y;
      out[start + i * 3 + 2] = h[i].z;
    }
  }

  hand(r.leftHandLandmarks, lhStart);
  hand(r.rightHandLandmarks, rhStart);
  return out;
}
