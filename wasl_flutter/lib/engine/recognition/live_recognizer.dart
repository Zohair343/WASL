// Real sign recognition for the existing Sign -> Text screen (replaces the simulated DemoRecognizer there).
//
//   camera image stream -> [worker isolate: RGB -> MediaPipe Holistic -> segmenter -> classifier]
//     -> top-3 glosses per finished sign -> SentenceSession (live_llm.py slot logic) -> llm_server.py (Gemini)
//     -> sentence text -> onText() -> the screen's existing result card.
//
// Lifecycle: prepare() (models load in the worker) -> begin() on Start -> finish() on Stop (waits for the LLM)
// or cancel() on blur / camera switch / dispose. Every capture has its own session id; anything that arrives
// for an older session (frames, results, LLM answers) is discarded.
import 'dart:async';
import 'dart:isolate';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'frame_convert.dart';
import 'recognition_worker.dart';
import 'recognizer.dart';
import 'sentence_client.dart';
import 'sentence_session.dart';
import 'sign_segmenter.dart';

/// Recognition needs the Android/iOS camera stream + native MediaPipe runtime.
bool get recognitionSupported => !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

/// Build with --dart-define=WASL_DEBUG=true to see capture statistics in the existing toast after Stop (off by default).
const bool kWaslDebug = bool.fromEnvironment('WASL_DEBUG');

/// Why a capture cannot produce text; the screen turns these into a message (they were silent before).
enum RecognitionProblem {
  /// models could not be loaded / the session could not start
  unavailable,

  /// the camera delivered no frames to the recogniser
  noVideo,

  /// signs were recognised but the sentence could not be built (server unreachable, error, quota, LLM not used)
  sentenceFailed,
}

void _log(String m) => debugPrint('[WASL] $m'); // visible with: adb logcat -s flutter

class LiveRecognizer {
  LiveRecognizer({SentenceClient? client}) : _client = client ?? SentenceClient();

  final SentenceClient _client;

  Isolate? _isolate;
  ReceivePort? _events;
  SendPort? _worker;
  Future<bool>? _preparing;
  bool _disposed = false;

  // active capture
  int _sid = 0;
  bool _active = false;
  SentenceSession? _session;
  CameraController? _camera;
  CameraDescription? _desc;
  Completer<void>? _started;
  Completer<void>? _stopped;
  String? _lastText;
  void Function(String text)? _onText;
  void Function(RecognitionProblem p)? _onProblem;
  final Set<RecognitionProblem> _reported = {};
  Timer? _watchdog;

  // frame hand-off (newest frame wins, at most one frame in the worker)
  CameraImage? _latest;
  // frames handed to the worker that it has not acknowledged yet: one in MediaPipe + one being converted
  int _inFlight = 0;
  static const _maxInFlight = 2;
  bool _loggedFirst = false;
  int _frames = 0, _poseFrames = 0, _handFrames = 0, _bothHandFrames = 0, _signs = 0, _shortSegs = 0;
  double _firstClock = -1, _lastClock = 0;
  String _frameInfo = '-';

  /// One-line statistics of the last capture (debug builds only; see [kWaslDebug]).
  String debugSummary() {
    if (_frames == 0) return 'no frames processed';
    List<int> sorted(List<int> v) => [...v]..sort();
    String med(List<int> v) => v.isEmpty ? '-' : '${sorted(v)[v.length ~/ 2] ~/ 1000}';
    final secs = (_lastClock - _firstClock).clamp(0.001, 1e9);
    final fps = (_frames - 1) / secs;
    String pct(int n) => '${(100 * n / _frames).round()}%';
    return '${fps.toStringAsFixed(1)} fps | $_frameInfo | pose ${pct(_poseFrames)} hands ${pct(_handFrames)} both ${pct(_bothHandFrames)} | '
        'mp ${med(landmarkUs)} ms conv ${med(convertUs)} ms | signs $_signs short $_shortSegs';
  }

  /// Timing of the last session, for the perf report (debug only; never shown in the UI).
  final List<int> convertUs = [], landmarkUs = [], logicUs = [];
  int modelLoadMs = 0;
  String? lastError; // internal diagnostics only

  bool get ready => _worker != null;

  /// Loads the model assets and starts the worker once. Safe to call repeatedly. Returns false if unavailable.
  Future<bool> prepare() {
    if (!recognitionSupported || _disposed) return Future.value(false);
    return _preparing ??= _prepare();
  }

  Future<bool> _prepare() async {
    try {
      final task = await rootBundle.load('assets/recognition/holistic_landmarker.task');
      final weights = await rootBundle.load('assets/recognition/sign_model.f32');
      final manifest = await rootBundle.loadString('assets/recognition/sign_model.json');
      final config = await rootBundle.loadString('assets/recognition/config.json');
      final events = ReceivePort();
      final up = Completer<bool>();
      events.listen((m) {
        if (m is WorkerReady) {
          _worker = m.port;
          modelLoadMs = m.loadMs;
          if (!up.isCompleted) up.complete(true);
        } else if (m is WorkerError && !up.isCompleted) {
          lastError = m.message;
          up.complete(false);
        } else {
          _onWorker(m);
        }
      });
      _events = events;
      _isolate = await Isolate.spawn(
        recognitionWorkerMain,
        WorkerInit(
          reply: events.sendPort,
          task: TransferableTypedData.fromList([task.buffer.asUint8List(task.offsetInBytes, task.lengthInBytes)]),
          weights: TransferableTypedData.fromList([weights.buffer.asUint8List(weights.offsetInBytes, weights.lengthInBytes)]),
          manifestJson: manifest,
          configJson: config,
        ),
        errorsAreFatal: false,
      );
      final ok = await up.future;
      _log(ok ? 'models ready (worker start $modelLoadMs ms)' : 'MODEL LOAD FAILED: $lastError');
      if (!ok) _teardown();
      return ok;
    } catch (e) {
      lastError = '$e';
      _log('MODEL LOAD FAILED: $e');
      _teardown();
      return false;
    }
  }

  void _onWorker(Object? m) {
    if (m is SessionStarted) {
      if (m.id == _sid) _started?.complete();
    } else if (m is SessionStopped) {
      if (m.id == _sid) _stopped?.complete();
    } else if (m is WorkerError) {
      lastError = m.message;
      debugPrint('recognition worker: ${m.message}');
      final st = _started;
      if (st != null && !st.isCompleted) st.completeError(StateError(m.message));
    } else if (m is FrameResult) {
      if (_inFlight > 0) _inFlight--;
      if (m.outcomeKind != -1 && m.session == _sid && _active) {
        convertUs.add(m.convertUs);
        landmarkUs.add(m.landmarkUs);
        _frames++;
        if (m.poseSeen) _poseFrames++;
        if (m.handsSeen > 0) _handFrames++;
        if (m.handsSeen == 2) _bothHandFrames++;
        if (_firstClock < 0) _firstClock = m.clock;
        _lastClock = m.clock;
        if (m.outcomeKind == 0) _signs++;
        if (m.outcomeKind == 1) _shortSegs++;
        if (_frames % 30 == 0) {
          _log('frames=$_frames pose-detected=$_poseFrames hands-detected=$_handFrames signing=${m.signing} landmarks=${m.landmarkUs ~/ 1000}ms');
        }
        if (m.outcomeKind != null) _log('segment finished: kind=${m.outcomeKind == 0 ? 'sign' : 'too-short'} frames=${m.segmentFrames} top3=${m.top3}');
        logicUs.add(m.logicUs);
        SegmentOutcome? outcome;
        if (m.outcomeKind != null) {
          outcome = m.outcomeKind == SegmentKind.sign.index
              ? SegmentOutcome.sign([for (final g in m.top3) GlossScore(g[0] as String, g[1] as double)], m.segmentFrames)
              : SegmentOutcome.tooShort(m.segmentFrames);
        }
        _session?.onFrame(outcome: outcome, signing: m.signing, clock: m.clock);
      }
      _pump();
    }
  }

  /// Starts recognising from [camera]'s image stream. [onText] receives each LLM sentence (replacing the last).
  Future<bool> begin({
    required CameraController camera,
    required CameraDescription description,
    required void Function(String text) onText,
    void Function(RecognitionProblem problem)? onProblem,
    String language = 'en',
  }) async {
    cancel();
    _client.language = language == 'ur' ? 'ur' : 'en';
    _onProblem = onProblem;
    _reported.clear();
    if (!await prepare() || _worker == null) {
      _log('capture NOT started: recognition models unavailable ($lastError)');
      _problem(RecognitionProblem.unavailable);
      return false;
    }
    final id = ++_sid;
    _inFlight = 0;
    _loggedFirst = false;
    _frames = _poseFrames = _handFrames = _bothHandFrames = _signs = _shortSegs = 0;
    _firstClock = -1;
    _lastClock = 0;
    _desc = description;
    _camera = camera;
    _lastText = null;
    _onText = onText;
    convertUs.clear();
    landmarkUs.clear();
    logicUs.clear();
    _session = _newSession(id);
    final started = _started = Completer<void>();
    _worker!.send(StartSession(id));
    try {
      await started.future.timeout(const Duration(seconds: 30));
    } catch (e) {
      lastError = 'session start failed: $e';
      if (id == _sid) {
        _problem(RecognitionProblem.unavailable);
        cancel();
      }
      return false;
    }
    if (id != _sid) return false; // superseded while starting
    _active = true;
    _log('session $id started, llm configured=${_client.configured} (${_client.endpoint})');
    try {
      await camera.startImageStream(_onImage);
    } catch (e) {
      lastError = '$e';
      _log('startImageStream FAILED: $e');
      _problem(RecognitionProblem.noVideo);
      cancel();
      return false;
    }
    _watchdog?.cancel();
    _watchdog = Timer(const Duration(seconds: 6), () {
      if (_active && id == _sid && _frames == 0) _problem(RecognitionProblem.noVideo);
    });
    return true;
  }

  void _onImage(CameraImage img) {
    if (!_active) return;
    _latest = img; // an older, not yet sent frame is simply replaced
    _pump();
  }

  void _pump() {
    final img = _latest;
    if (!_active || _inFlight >= _maxInFlight || img == null || _worker == null) return;
    final d = _desc;
    final FramePixelFormat fmt;
    switch (img.format.group) {
      case ImageFormatGroup.yuv420:
        fmt = FramePixelFormat.yuv420;
      case ImageFormatGroup.nv21:
        fmt = FramePixelFormat.nv21;
      case ImageFormatGroup.bgra8888:
        fmt = FramePixelFormat.bgra8888;
      default:
        lastError = 'unsupported camera format ${img.format.group}';
        _log(lastError!);
        return;
    }
    if (fmt == FramePixelFormat.yuv420 && img.planes.length < 3) {
      // some Android versions report YUV420 as NV21-like semi-planar in 2 planes
      lastError = 'unexpected YUV plane count ${img.planes.length}';
      _log(lastError!);
      return;
    }
    _latest = null;
    _inFlight++;
    if (!_loggedFirst) {
      _loggedFirst = true;
      _frameInfo = '${img.width}x${img.height} ${img.format.group.name} rot=${d?.sensorOrientation}';
      _log('first frame: ${img.width}x${img.height} ${img.format.group} planes=${img.planes.length} sensorOrientation=${d?.sensorOrientation} lens=${d?.lensDirection}');
    }
    final android = defaultTargetPlatform == TargetPlatform.android;
    _worker!.send(
      FrameMsg(
        session: _sid,
        format: fmt,
        width: img.width,
        height: img.height,
        // Android delivers sensor-oriented frames -> rotate clockwise by sensorOrientation; iOS frames are
        // already upright but mirrored for the front camera -> un-mirror them.
        rotation: android ? (d?.sensorOrientation ?? 0) : 0,
        mirror: !android && d?.lensDirection == CameraLensDirection.front,
        planes: [
          for (final p in img.planes) FramePlaneMsg(TransferableTypedData.fromList([p.bytes]), p.bytesPerRow, p.bytesPerPixel ?? 1),
        ],
      ),
    );
  }

  Future<void> _stopStream() async {
    final c = _camera;
    _camera = null;
    _latest = null;
    if (c == null) return;
    try {
      if (c.value.isStreamingImages) await c.stopImageStream();
    } catch (_) {}
  }

  /// Stop pressed: stop the camera stream, wait for any LLM answer in flight, build what is still queued, and
  /// return the final text (null when nothing was recognised or the LLM was unavailable).
  Future<RecognitionResult?> finish() async {
    final s = _session;
    if (!_active || s == null) return null;
    _active = false;
    _watchdog?.cancel();
    if (_frames == 0) _problem(RecognitionProblem.noVideo);
    await _stopStream();
    _sendStop();
    await s.finish(); // the session stays valid until here, so pending signs are still sent
    final text = _lastText;
    _session = null;
    _onText = null;
    _onProblem = null;
    if (text == null || text.isEmpty) return null;
    return RecognitionResult(text: text, isDemo: false, engine: 'WASL on-device recognition + LLM', notes: const []);
  }

  SentenceSession _newSession(int id) => SentenceSession(
    build: _client.build,
    onSentence: (s) {
      // A sentence that arrives after Stop / the 10 s cut-off still belongs to this capture; only a newer or
      // cancelled session (id changed) discards it.
      if (id != _sid) return;
      _log('sentence received: $s');
      _lastText = s;
      _onText?.call(s);
    },
    onFailure: (e) {
      lastError = '$e';
      _log('NO SENTENCE: $e (check server URL / tunnel / key)');
      if (id == _sid) _problem(RecognitionProblem.sentenceFailed);
    },
  );

  void _problem(RecognitionProblem p) {
    if (!_reported.add(p)) return;
    _log('PROBLEM: $p');
    _onProblem?.call(p);
  }

  // ---- test hooks (no camera): start a session without an image stream and feed worker results by hand
  @visibleForTesting
  Future<bool> beginForTest({required CameraDescription description, required void Function(String) onText, void Function(RecognitionProblem)? onProblem}) async {
    cancel();
    _onProblem = onProblem;
    _reported.clear();
    if (!await prepare() || _worker == null) return false;
    final id = ++_sid;
    _frames = 0;
    _desc = description;
    _lastText = null;
    _onText = onText;
    _session = _newSession(id);
    final started = _started = Completer<void>();
    _worker!.send(StartSession(id));
    await started.future.timeout(const Duration(seconds: 30));
    _active = true;
    return true;
  }

  @visibleForTesting
  int get currentSession => _sid;

  @visibleForTesting
  void feedForTest(FrameResult r) => _onWorker(r);

  void _sendStop() {
    final id = _sid;
    _stopped = Completer<void>();
    _worker?.send(StopSession(id));
  }

  /// Abandon the current capture without producing a result (blur, camera switch, app paused, dispose).
  void cancel() {
    final had = _active || _session != null;
    _active = false;
    _watchdog?.cancel();
    _session?.cancel();
    _session = null;
    _onText = null;
    _onProblem = null;
    _latest = null;
    if (had) {
      unawaited(_stopStream());
      _sid++; // anything still in flight belongs to a dead session
      _sendStopFor(_sid - 1);
    }
  }

  void _sendStopFor(int id) => _worker?.send(StopSession(id));

  void _teardown() {
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _events?.close();
    _events = null;
    _worker = null;
    _preparing = null;
    _inFlight = 0;
  }

  /// Frees the worker (models, landmarker). prepare() can bring it back.
  void release() {
    cancel();
    final iso = _isolate;
    if (iso != null) {
      _worker?.send(DisposeWorker());
      // give the worker a moment to dispose native resources, then make sure it is gone
      Timer(const Duration(seconds: 2), () => iso.kill(priority: Isolate.beforeNextEvent));
    }
    _events?.close();
    _events = null;
    _isolate = null;
    _worker = null;
    _preparing = null;
    _inFlight = 0;
  }

  void dispose() {
    _disposed = true;
    release();
    _client.close();
  }
}
