// Signer mode: Sign -> Text with the device camera.
// Flow: sign to the camera -> check the text ("Is this right?") -> heard aloud.
// Recognition runs on the device (LiveRecognizer: MediaPipe Holistic + the PSL model); the sentence comes from
// the LLM service (FYP_Backend/llm_server.py) and is shown in the existing result card.
import 'dart:async';

import 'package:camera/camera.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:permission_handler/permission_handler.dart';

import '../engine/recognition/live_recognizer.dart';
import '../nav.dart';
import '../services/speech.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../ui/chrome.dart';
import '../ui/kit.dart';

// Optional build-time camera settings for measuring on a device (defaults = the original behaviour):
//   --dart-define=WASL_CAM_PRESET=high|veryHigh   --dart-define=WASL_CAM_FPS=30
const _camPresetName = String.fromEnvironment('WASL_CAM_PRESET', defaultValue: 'medium');
const _camFps = int.fromEnvironment('WASL_CAM_FPS');
ResolutionPreset get _camPreset => switch (_camPresetName) {
  'high' => ResolutionPreset.high,
  'veryHigh' => ResolutionPreset.veryHigh,
  _ => ResolutionPreset.medium,
};
bool _isUrdu(String? s) => RegExp('[؀-ۿ]').hasMatch(s ?? '');

class _Guide extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    // viewBox 300x400, preserveAspectRatio xMidYMid slice
    final s = size.width / 300 > size.height / 400 ? size.width / 300 : size.height / 400;
    canvas.save();
    canvas.translate((size.width - 300 * s) / 2, (size.height - 400 * s) / 2);
    canvas.scale(s);
    final white = const Color(0xFFFFFDF8);
    final corner = Paint()
      ..color = white.withValues(alpha: 0.95)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    for (final d in const [
      'M28 70 V40 Q28 28 40 28 H70',
      'M230 28 H260 Q272 28 272 40 V70',
      'M272 330 V360 Q272 372 260 372 H230',
      'M70 372 H40 Q28 372 28 360 V330',
    ]) {
      canvas.drawPath(_svg(d), corner);
    }
    final dashed = Paint()
      ..color = white.withValues(alpha: 0.75)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2;
    void dash(Path p) {
      for (final m in p.computeMetrics()) {
        var d = 0.0;
        while (d < m.length) {
          canvas.drawPath(m.extractPath(d, (d + 7).clamp(0, m.length).toDouble()), dashed);
          d += 14;
        }
      }
    }

    dash(Path()..addOval(Rect.fromCenter(center: const Offset(150, 128), width: 88, height: 108)));
    dash(
      Path()
        ..moveTo(62, 300)
        ..cubicTo(70, 236, 104, 206, 150, 206)
        ..cubicTo(196, 206, 230, 236, 238, 300),
    );
    dash(Path()..addRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(44, 236, 70, 80), const Radius.circular(20))));
    dash(Path()..addRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(186, 236, 70, 80), const Radius.circular(20))));
    canvas.restore();
  }

  /// Tiny SVG path parser for the guide corners (M, V, H, Q).
  Path _svg(String d) {
    final p = Path();
    final t = d.split(' ');
    var x = 0.0, y = 0.0;
    var i = 0;
    while (i < t.length) {
      final tok = t[i];
      final cmd = tok[0];
      final first = tok.length > 1 ? tok.substring(1) : t[++i];
      if (cmd == 'M') {
        x = double.parse(first);
        y = double.parse(t[++i]);
        p.moveTo(x, y);
      } else if (cmd == 'V') {
        y = double.parse(first);
        p.lineTo(x, y);
      } else if (cmd == 'H') {
        x = double.parse(first);
        p.lineTo(x, y);
      } else if (cmd == 'Q') {
        final cx = double.parse(first), cy = double.parse(t[++i]);
        final ex = double.parse(t[++i]), ey = double.parse(t[++i]);
        p.quadraticBezierTo(cx, cy, ex, ey);
        x = ex;
        y = ey;
      }
      i++;
    }
    return p;
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}

class CameraScreen extends StatefulWidget {
  const CameraScreen({super.key});
  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen> with WidgetsBindingObserver {
  bool _focused = false;
  PermissionStatus? _perm;
  CameraController? _cam;
  List<CameraDescription> _cameras = const [];
  CameraLensDirection _facing = CameraLensDirection.front;
  String _state = 'starting'; // starting | ready | capturing | processing
  int _elapsed = 0;
  Map<String, dynamic>? _result; // { text, isDemo, confirmed }
  bool _editing = false;
  final TextEditingController _draft = TextEditingController();
  final LiveRecognizer _recognizer = LiveRecognizer();
  Timer? _tick, _stop;
  bool _starting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final focused = TickerMode.of(context);
    if (focused && !_focused) {
      _focused = true;
      _onFocus();
    } else if (!focused && _focused) {
      _focused = false;
      _onBlur();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed && _focused) {
      _refreshPermission().then((_) => _startCamera());
    } else if (s == AppLifecycleState.paused) {
      _tick?.cancel(); // a capture cannot continue in the background: drop it like a blur does
      _stop?.cancel();
      _releaseCamera();
      if (mounted) setState(() => _state = 'starting');
    }
  }

  Future<void> _refreshPermission() async {
    try {
      final st = await Permission.camera.status;
      if (mounted) setState(() => _perm = st);
    } catch (_) {
      if (mounted) setState(() => _perm = PermissionStatus.denied);
    }
  }

  Future<void> _onFocus() async {
    await _refreshPermission();
    if (!mounted) return;
    if (_perm == PermissionStatus.denied) {
      // like the original: ask as soon as the screen is shown, while the system still lets us
      try {
        final st = await Permission.camera.request();
        if (mounted) setState(() => _perm = st);
      } catch (_) {}
    }
    await _startCamera();
  }

  void _onBlur() {
    _tick?.cancel();
    _stop?.cancel();
    _releaseCamera();
    stopSpeaking();
    if (mounted) setState(() => _state = 'starting');
  }

  Future<void> _startCamera() async {
    if (_starting || !_focused || _perm?.isGranted != true) return;
    _starting = true;
    try {
      if (_cameras.isEmpty) _cameras = await availableCameras();
      final desc = _cameras.where((c) => c.lensDirection == _facing).firstOrNull ?? _cameras.firstOrNull;
      if (desc == null) {
        if (mounted) context.app.toast(context.app.t('cam.noCamera'));
        return;
      }
      await _cam?.dispose();
      final c = CameraController(desc, _camPreset, enableAudio: false, fps: _camFps > 0 ? _camFps : null);
      _cam = c;
      await c.initialize();
      if (!mounted || !_focused) {
        await c.dispose();
        _cam = null;
        return;
      }
      setState(() => _state = _state == 'starting' ? 'ready' : _state);
      _recognizer.prepare(); // load models in the background while the user frames themselves
    } catch (_) {
      if (mounted) context.app.toast(context.app.t('cam.noCamera'));
    } finally {
      _starting = false;
    }
  }

  void _releaseCamera() {
    _recognizer.release(); // drops any capture in progress and frees the models
    final c = _cam;
    _cam = null;
    c?.dispose();
  }

  Future<void> _switchCamera() async {
    _tick?.cancel();
    _stop?.cancel();
    _recognizer.cancel(); // the capture belongs to the camera being replaced
    setState(() {
      _facing = _facing == CameraLensDirection.front ? CameraLensDirection.back : CameraLensDirection.front;
      _state = 'starting';
    });
    await _startCamera();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    _stop?.cancel();
    _releaseCamera();
    _draft.dispose();
    _recognizer.dispose();
    stopSpeaking();
    super.dispose();
  }

  void _startCapture() {
    _tick?.cancel();
    _stop?.cancel();
    setState(() {
      _state = 'capturing';
      _elapsed = 0;
    });
    final cam = _cam;
    if (cam != null && cam.value.isInitialized) {
      _recognizer
          .begin(camera: cam, description: cam.description, onText: _showRecognised, onProblem: _recognitionProblem, language: context.app.lang)
          .then((ok) {
            // recognition could not start (models / camera stream): do not pretend to be capturing
            if (!ok && mounted && _state == 'capturing') {
              _tick?.cancel();
              _stop?.cancel();
              setState(() => _state = 'ready');
            }
          });
    }
    final t0 = DateTime.now();
    _tick = Timer.periodic(const Duration(milliseconds: 250), (_) => setState(() => _elapsed = DateTime.now().difference(t0).inSeconds));
    // No automatic stop: recognition runs until the user presses Stop (the original 10 s cut-off is removed).
  }

  Future<void> _stopCapture() async {
    _tick?.cancel();
    _stop?.cancel();
    setState(() => _state = 'processing');
    try {
      final r = await _recognizer.finish();
      if (!mounted) return;
      if (r != null) _showRecognised(r.text);
      if (kWaslDebug) context.app.toast(_recognizer.debugSummary(), 12000);
    } finally {
      if (mounted) setState(() => _state = 'ready');
    }
  }

  /// Tell the user why nothing will appear (these failures used to be silent).
  void _recognitionProblem(RecognitionProblem p) {
    if (!mounted) return;
    final app = context.app;
    app.toast(
      app.t(switch (p) {
        RecognitionProblem.unavailable => 'cam.recogUnavailable',
        RecognitionProblem.noVideo => 'cam.noVideo',
        RecognitionProblem.sentenceFailed => 'cam.sentenceFailed',
      }),
      5000,
    );
  }

  /// New LLM sentence for the current capture: replaces the text in the result card (same shape as before).
  void _showRecognised(String text) {
    if (!mounted || _result?['text'] == text) return;
    setState(() {
      _result = {'text': text, 'isDemo': false, 'confirmed': false};
      _editing = false;
    });
  }

  void _speakResult([String? text]) {
    final t = text ?? _result?['text'] as String?;
    if (t == null || t.isEmpty) return;
    speak(t, _isUrdu(t) ? 'ur-PK' : 'en-US');
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final granted = _perm?.isGranted == true;
    final canAskAgain = _perm != PermissionStatus.permanentlyDenied && _perm != PermissionStatus.restricted;
    final statusLabel = {
      'ready': app.t('cam.ready'),
      'capturing': app.t('cam.capturing'),
      'processing': app.t('cam.processing'),
      'starting': app.t('cam.starting'),
    }[_state]!;
    final dot = {
      'ready': const Color(0xFF7FD3AE),
      'capturing': const Color(0xFFE8957F),
      'processing': const Color(0xFFE3B04B),
      'starting': const Color(0xFFB9B6AA),
    }[_state]!;
    final on = _state == 'capturing';
    final canRecord = granted && (_state == 'ready' || on);
    return Screen(
      brandHeader: true,
      right: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: AppColors.glassFill,
          borderRadius: BorderRadius.circular(Radii.pill),
          border: Border.all(color: AppColors.glassLine),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            Icon(LucideIcons.hand, size: 15, color: AppColors.primaryText),
            T(app.t('cam.title'), weight: 'semibold', size: 12, color: AppColors.textMuted),
          ],
        ),
      ),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 460),
            child: AspectRatio(
              aspectRatio: 3 / 4,
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xFF0F1311),
                  borderRadius: BorderRadius.circular(Radii.xl),
                  border: Border.all(color: AppColors.hairline),
                  boxShadow: shadow(14),
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (granted && _focused && _cam != null && _cam!.value.isInitialized) _preview(),
                    if (granted) IgnorePointer(child: CustomPaint(painter: _Guide())),
                    if (granted)
                      Positioned(
                        top: 12,
                        left: 12,
                        right: 12,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Semantics(
                              liveRegion: true,
                              child: Container(
                                height: 32,
                                padding: const EdgeInsets.symmetric(horizontal: 12),
                                decoration: BoxDecoration(
                                  color: const Color.fromRGBO(12, 15, 13, 0.6),
                                  borderRadius: BorderRadius.circular(Radii.pill),
                                  border: Border.all(color: const Color.fromRGBO(243, 237, 225, 0.1)),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  spacing: 8,
                                  children: [
                                    Container(
                                      width: 8,
                                      height: 8,
                                      decoration: BoxDecoration(shape: BoxShape.circle, color: dot),
                                    ),
                                    T(statusLabel, weight: 'semibold', size: 12, color: const Color(0xFFF3EDE1)),
                                  ],
                                ),
                              ),
                            ),
                            IconBtn(
                              icon: LucideIcons.switchCamera,
                              label: app.t('cam.switch'),
                              size: 40,
                              color: const Color(0xFFF3EDE1),
                              background: const Color.fromRGBO(12, 15, 13, 0.6),
                              onTap: _switchCamera,
                            ),
                          ],
                        ),
                      ),
                    if (on)
                      Positioned(
                        bottom: 14,
                        left: 0,
                        right: 0,
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                            decoration: BoxDecoration(color: const Color.fromRGBO(12, 15, 13, 0.6), borderRadius: BorderRadius.circular(Radii.pill)),
                            child: T('${_elapsed ~/ 60}:${(_elapsed % 60).toString().padLeft(2, '0')}', weight: 'semibold', size: 12, color: const Color(0xFFF3EDE1)),
                          ),
                        ),
                      ),
                    if (_perm != null && !granted) _permissionOverlay(app, canAskAgain),
                  ],
                ),
              ),
            ),
          ),
        ),
        Glass(
          radius: Radii.lg,
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
          child: Row(
            spacing: 12,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.primarySoft,
                  border: Border.all(color: const Color.fromRGBO(127, 211, 174, 0.35), width: 2),
                ),
                clipBehavior: Clip.antiAlias,
                child: Image.asset('assets/brand/aariz.webp', fit: BoxFit.cover),
              ),
              Expanded(child: T(app.t('cam.guide'), size: 13.5, color: AppColors.textMuted)),
            ],
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.center,
          spacing: 26,
          children: [
            IconBtn(icon: LucideIcons.switchCamera, label: app.t('cam.switch'), size: 46, disabled: !granted, onTap: _switchCamera),
            _recButton(app, on, canRecord),
            IconBtn(icon: LucideIcons.keyboard, label: app.t('mode.textToSign'), size: 46, onTap: () => Nav.goTab('translate')),
          ],
        ),
        _resultCard(app),
      ],
    );
  }

  Widget _preview() {
    final c = _cam!;
    final ps = c.value.previewSize!; // landscape-oriented sensor size
    // cover-fit the portrait preview inside the card
    return ClipRect(
      child: FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(width: ps.height, height: ps.width, child: CameraPreview(c)),
      ),
    );
  }

  Widget _permissionOverlay(AppState app, bool canAskAgain) {
    return Container(
      color: const Color(0xFF152C23),
      padding: const EdgeInsets.all(28),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 64,
            height: 64,
            margin: const EdgeInsets.only(bottom: 14),
            decoration: BoxDecoration(
              color: const Color.fromRGBO(127, 211, 174, 0.12),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color.fromRGBO(127, 211, 174, 0.2)),
            ),
            child: const Icon(LucideIcons.shieldCheck, size: 32, color: Color(0xFF7FD3AE)),
          ),
          T(app.t('cam.permTitle'), weight: 'bold', size: 18, color: const Color(0xFFF3EDE1), textAlign: TextAlign.center),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: T(canAskAgain ? app.t('cam.permBody') : app.t('cam.permDenied'), size: 13.5, color: const Color(0xFFB9B6AA), textAlign: TextAlign.center),
          ),
          PrimaryButton(
            label: canAskAgain ? app.t('cam.allow') : app.t('common.retry'),
            onTap: () async {
              if (canAskAgain) {
                final st = await Permission.camera.request();
                if (mounted) setState(() => _perm = st);
                await _startCamera();
              } else {
                await openAppSettings();
              }
            },
          ),
        ],
      ),
    );
  }

  Widget _recButton(AppState app, bool on, bool canRecord) {
    return Opacity(
      opacity: canRecord ? 1 : 0.4,
      child: Semantics(
        button: true,
        selected: on,
        label: on ? app.t('cam.stop') : app.t('cam.start'),
        child: Pressable(
          semanticsButton: false,
          scale: 0.96,
          disabled: !canRecord,
          onTap: () {
            tap();
            on ? _stopCapture() : _startCapture();
          },
          builder: (c, p) => Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              Container(
                width: 74,
                height: 74,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.surface,
                  border: Border.all(color: AppColors.accent, width: 3),
                  boxShadow: on ? shadow(12, AppColors.accent) : shadow(10),
                ),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  width: on ? 30 : 52,
                  height: on ? 30 : 52,
                  decoration: BoxDecoration(color: AppColors.accent, borderRadius: BorderRadius.circular(on ? 9 : 26)),
                  child: Icon(on ? Icons.stop_rounded : LucideIcons.video, size: on ? 20 : 22, color: const Color(0xFFF3EDE1)),
                ),
              ),
              T(on ? app.t('cam.stop') : app.t('cam.start'), weight: 'bold', size: 12),
            ],
          ),
        ),
      ),
    );
  }

  Widget _resultCard(AppState app) {
    final r = _result;
    final align = (r != null && _isUrdu(r['text'] as String)) ? TextAlign.right : TextAlign.start;
    return Glass(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            spacing: 8,
            children: [
              T(app.t('cam.result'), weight: 'bold', size: 14),
              const Spacer(),
              if (r?['isDemo'] == true) WBadge(tone: 'demo', icon: LucideIcons.info, label: app.t('common.simulated')),
              if (r?['confirmed'] == true) WBadge(tone: 'ok', icon: LucideIcons.circleCheck, label: app.t('cam.confirmed')),
            ],
          ),
          if (r == null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: T(app.t('cam.resultEmpty'), size: 15, color: AppColors.textFaint),
            )
          else if (_editing) ...[
            Container(
              margin: const EdgeInsets.only(top: 8),
              constraints: const BoxConstraints(minHeight: 64),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color.fromRGBO(18, 21, 19, 0.6),
                borderRadius: BorderRadius.circular(Radii.md),
                border: Border.all(color: const Color.fromRGBO(127, 211, 174, 0.5)),
              ),
              child: TextField(
                controller: _draft,
                autofocus: true,
                maxLines: null,
                onChanged: (_) => setState(() {}),
                textAlign: _isUrdu(_draft.text) ? TextAlign.right : TextAlign.start,
                textDirection: _isUrdu(_draft.text) ? TextDirection.rtl : null,
                style: TextStyle(fontFamily: Fonts.sans, fontWeight: FontWeight.w600, fontSize: 18, color: AppColors.text),
                cursorColor: AppColors.primaryText,
                decoration: const InputDecoration(border: InputBorder.none, isDense: true, contentPadding: EdgeInsets.zero),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: T(app.t('cam.editHint'), size: 12.5, color: AppColors.textMuted),
            ),
          ] else
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: T(r['text'] as String, weight: 'bold', size: 20, textAlign: align),
            ),
          if (r != null && r['confirmed'] != true)
            Container(
              margin: const EdgeInsets.only(top: 12),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.glassFill,
                borderRadius: BorderRadius.circular(Radii.md),
                border: Border.all(color: AppColors.hairline),
              ),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  SizedBox(width: 110, child: T(app.t('cam.isRight'), weight: 'bold', size: 14)),
                  if (_editing)
                    PrimaryButton(
                      compact: true,
                      icon: LucideIcons.check,
                      label: app.t('common.done'),
                      onTap: () {
                        final v = _draft.text.trim().isEmpty ? r['text'] as String : _draft.text.trim();
                        setState(() {
                          _result = {...r, 'text': v, 'confirmed': true};
                          _editing = false;
                        });
                        _speakResult(v);
                      },
                    )
                  else ...[
                    PrimaryButton(
                      compact: true,
                      icon: LucideIcons.check,
                      label: app.t('common.yes'),
                      onTap: () {
                        setState(() => _result = {...r, 'confirmed': true});
                        _speakResult();
                      },
                    ),
                    GhostButton(
                      icon: LucideIcons.pencil,
                      label: app.t('common.edit'),
                      onTap: () => setState(() {
                        _draft.text = r['text'] as String;
                        _editing = true;
                      }),
                    ),
                  ],
                ],
              ),
            ),
          if (r != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Row(
                spacing: 8,
                children: [
                  Expanded(
                    child: GhostButton(
                      icon: LucideIcons.copy,
                      label: app.t('common.copy'),
                      tone: 'green',
                      onTap: () async {
                        await Clipboard.setData(ClipboardData(text: r['text'] as String));
                        app.toast(app.t('common.copied'));
                      },
                    ),
                  ),
                  Expanded(
                    child: GhostButton(icon: LucideIcons.volume2, label: app.t('common.readAloud'), tone: 'green', onTap: _speakResult),
                  ),
                  Expanded(
                    child: GhostButton(
                      icon: LucideIcons.eraser,
                      label: app.t('common.clear'),
                      onTap: () {
                        setState(() {
                          _result = null;
                          _editing = false;
                        });
                        stopSpeaking();
                      },
                    ),
                  ),
                ],
              ),
            ),
          if (r?['isDemo'] == true)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Notice(icon: LucideIcons.info, text: app.t('cam.demoNote')),
            ),
        ],
      ),
    );
  }
}
