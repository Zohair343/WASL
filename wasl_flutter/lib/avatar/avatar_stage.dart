// <AvatarStage>: renders AARIZ.
//  * one stage per mounted screen; only the visible stage advances the animation clock
//  * backdrop painted in Flutter (charcoal + slow emerald/amber aura) exactly like the
//    original GL backdrop shader, so it looks the same on every platform
//  * one-finger orbit, pinch zoom, zoom/reset buttons
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:vector_math/vector_math_64.dart' show Vector3;

import '../state/app_state.dart';
import '../theme.dart';
import 'controller.dart';
import 'renderer.dart';

int _driver = 0; // id of the stage that advances the animation clock
int _nextId = 1;

Orbit _spherical(String framing) {
  final f = avatar.framing(framing);
  return Orbit.fromPose(f.pos, f.target);
}

class AvatarStage extends StatefulWidget {
  const AvatarStage({super.key, this.framing = 'upper', this.tools = true, this.children = const [], this.label, this.onReady, this.height});
  final String framing;
  final bool tools;
  final List<Widget> children;
  final String? label;
  final VoidCallback? onReady;
  final double? height;

  @override
  State<AvatarStage> createState() => _AvatarStageState();
}

class _AvatarStageState extends State<AvatarStage> with SingleTickerProviderStateMixin {
  final int id = _nextId++;
  late final Ticker _ticker;
  late Orbit orbit = _spherical(widget.framing);
  late Orbit goal = _spherical(widget.framing);
  final ValueNotifier<int> _frame = ValueNotifier(0);
  ui.Image? _image;
  bool _decoding = false;
  Duration _last = Duration.zero;
  double _clock = 0;
  Size _size = Size.zero;
  double _dpr = 1;
  Camera cam = Camera();
  bool _readyCalled = false;
  bool _enabledPrev = false;
  AppState? _app;
  String? _appliedKey;

  // gesture state
  double _radius0 = 1, _theta0 = 0, _phi0 = 0;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick)..start();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _app = AppScope.of(context);
    _dpr = MediaQuery.devicePixelRatioOf(context);
    final enabled = TickerMode.of(context);
    if (enabled && !_enabledPrev) {
      _driver = id;
      _last = Duration.zero;
    }
    _enabledPrev = enabled;
    _ensureAvatar();
  }

  void _ensureAvatar() {
    final app = _app!;
    if (!avatar.ready) avatar.ensure(app.settings.avatar, emblem: app.emblem, model: app.model, worker: app.renderWorker);
    final key = '${app.settings.avatar}|${app.settings.leftHanded}|${app.settings.reducedMotion}|${app.settings.speed}';
    if (key != _appliedKey) {
      _appliedKey = key;
      avatar.applySettings(
        avatarLook: app.settings.avatar,
        leftHanded: app.settings.leftHanded,
        reducedMotion: app.settings.reducedMotion,
        speed: app.settings.speed,
      );
    }
    if (!_readyCalled) {
      _readyCalled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => widget.onReady?.call());
    }
  }

  @override
  void didUpdateWidget(AvatarStage old) {
    super.didUpdateWidget(old);
    if (old.framing != widget.framing) goal = _spherical(widget.framing);
  }

  @override
  void dispose() {
    _ticker.dispose();
    if (_driver == id) _driver = 0;
    _image?.dispose();
    _frame.dispose();
    super.dispose();
  }

  void _onTick(Duration elapsed) {
    if (_size.isEmpty || !avatar.ready) return;
    final dt = _last == Duration.zero ? 0.0 : math.min(0.1, (elapsed - _last).inMicroseconds / 1e6);
    _last = elapsed;
    if (_driver == 0) _driver = id;
    // low-power mode renders every other frame (~30 fps)
    final lowPower = _app?.settings.lowPower ?? false;
    if (lowPower && (elapsed.inMilliseconds ~/ 16) % 2 == 1 && _image != null) return;
    _clock += dt;
    // ease the orbit towards its goal
    final k = math.min(1.0, dt * 7);
    orbit.radius += (goal.radius - orbit.radius) * k;
    orbit.phi += (goal.phi - orbit.phi) * k;
    orbit.theta += (goal.theta - orbit.theta) * k;
    orbit.target = orbit.target + (goal.target - orbit.target) * k;
    if (_driver == id) avatar.tick(dt);
    if (_decoding) {
      _frame.value++;
      return;
    }
    final scale = math.min(_dpr, lowPower ? 1.0 : 1.5);
    final w = math.max(16, (_size.width * scale).round());
    final h = math.max(16, (_size.height * scale).round());
    final aspect = w / h;
    cam
      ..position = orbit.position()
      ..target = orbit.target
      ..fovDeg = aspect < 0.8 ? 34 : 28;
    _decoding = true;
    void show(Uint8List pixels, int pw, int ph) {
      ui.decodeImageFromPixels(pixels, pw, ph, ui.PixelFormat.rgba8888, (img) {
        _decoding = false;
        if (!mounted) {
          img.dispose();
          return;
        }
        final old = _image;
        _image = img;
        old?.dispose();
        _frame.value++;
      });
    }

    final worker = avatar.worker;
    if (worker != null && avatar.model != null) {
      // heavy rasterisation happens on the worker isolate; the UI thread only poses the skeleton
      worker.render(avatar.skinMatrices(), cam, w, h).then((f) => show(f.pixels, f.width, f.height), onError: (_) => _decoding = false);
    } else {
      avatar.renderSync(cam, w, h);
      show(Uint8List.fromList(avatar.renderer!.pixels), w, h);
    }
  }

  // one finger: orbit · two fingers: pinch zoom
  void _scaleStart(ScaleStartDetails d) {
    _radius0 = goal.radius;
    _theta0 = goal.theta;
    _phi0 = goal.phi;
    _startFocal = d.localFocalPoint;
  }

  Offset _startFocal = Offset.zero;

  void _scaleUpdate(ScaleUpdateDetails d) {
    if (d.pointerCount >= 2) {
      goal.radius = (_radius0 / d.scale).clamp(0.9 * avatar.sizeFactor, 4.2 * avatar.sizeFactor).toDouble();
      return;
    }
    final delta = d.localFocalPoint - _startFocal;
    goal.theta = _theta0 - delta.dx * 0.008;
    goal.phi = (_phi0 - delta.dy * 0.006).clamp(math.pi * 0.18, math.pi * 0.62).toDouble();
  }

  void _zoom(double f) => goal.radius = (goal.radius * f).clamp(0.9 * avatar.sizeFactor, 4.2 * avatar.sizeFactor).toDouble();
  void _reset() => goal = _spherical(widget.framing);

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      image: true,
      label: widget.label ?? '${'AARIZ'}, the 3D signing avatar',
      child: Container(
        height: widget.height,
        constraints: const BoxConstraints(minHeight: 220),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(Radii.xl), color: AppColors.avatarBgBottom),
        clipBehavior: Clip.antiAlias,
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(Radii.xl),
          border: Border.all(color: const Color.fromRGBO(127, 211, 174, 0.22)),
        ),
        child: LayoutBuilder(
          builder: (context, c) {
            _size = Size(c.maxWidth, c.maxHeight.isFinite ? c.maxHeight : 300);
            return Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onScaleStart: _scaleStart,
                  onScaleUpdate: _scaleUpdate,
                  child: RepaintBoundary(
                    child: CustomPaint(painter: _StagePainter(this), size: Size.infinite),
                  ),
                ),
                ...widget.children,
                if (widget.tools)
                  Positioned(
                    top: 12,
                    right: 12,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final t in [
                          (LucideIcons.zoomIn, () => _zoom(0.8), 'Zoom in'),
                          (LucideIcons.zoomOut, () => _zoom(1.25), 'Zoom out'),
                          (LucideIcons.scanFace, _reset, 'Reset camera'),
                        ])
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: _ToolButton(icon: t.$1, onTap: t.$2, label: t.$3),
                          ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ToolButton extends StatefulWidget {
  const _ToolButton({required this.icon, required this.onTap, required this.label});
  final IconData icon;
  final VoidCallback onTap;
  final String label;
  @override
  State<_ToolButton> createState() => _ToolButtonState();
}

class _ToolButtonState extends State<_ToolButton> {
  bool _down = false;
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: widget.label,
    child: GestureDetector(
      onTapDown: (_) => setState(() => _down = true),
      onTapUp: (_) => setState(() => _down = false),
      onTapCancel: () => setState(() => _down = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _down ? 0.92 : 1,
        duration: const Duration(milliseconds: 90),
        child: Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: _down ? AppColors.glassFillStrong : const Color.fromRGBO(12, 15, 13, 0.55),
            border: Border.all(color: AppColors.hairline),
          ),
          child: Icon(widget.icon, size: 18, color: AppColors.textMuted),
        ),
      ),
    ),
  );
}

/// Backdrop (re-creation of the web stage `.stage` + `.stage::before`), blob shadow and the avatar image.
class _StagePainter extends CustomPainter {
  _StagePainter(this.s) : super(repaint: s._frame);
  final _AvatarStageState s;

  @override
  void paint(Canvas canvas, Size size) {
    final W = size.width, H = size.height;
    final rect = Offset.zero & size;
    // base: radial-gradient(130% 95% at 50% 0%, top -> top/bottom mix at 55% -> bottom)
    final top = AppColors.avatarBgTop, bottom = AppColors.avatarBgBottom;
    final mid = Color.lerp(bottom, top, 0.35)!;
    canvas.save();
    canvas.clipRect(rect);
    final baseM = Float64List.fromList([1.3 * W, 0, 0, 0, 0, 0.95 * H, 0, 0, 0, 0, 1, 0, 0.5 * W, 0, 0, 1]);
    canvas.drawRect(rect, Paint()..shader = ui.Gradient.radial(Offset.zero, 1, [top, mid, bottom], const [0, 0.55, 1], TileMode.clamp, baseM));
    // gold: radial-gradient(42% 30% at 50% 30%, gold 9% -> transparent 75%)
    final goldM = Float64List.fromList([0.42 * W * 0.75, 0, 0, 0, 0, 0.30 * H * 0.75, 0, 0, 0, 0, 1, 0, 0.5 * W, 0.3 * H, 0, 1]);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.radial(
          Offset.zero,
          1,
          [AppColors.gold.withValues(alpha: 0.09), AppColors.gold.withValues(alpha: 0)],
          const [0, 1],
          TileMode.clamp,
          goldM,
        ),
    );
    // living aura: slow turn + breathing (26 s CSS keyframes)
    final t = s._clock;
    final ang = 0.2 * math.sin(t * 0.24), sc = 1 + 0.03 * math.sin(t * 0.24 + 1);
    canvas.save();
    canvas.translate(0.5 * W, 0.4 * H);
    canvas.rotate(ang);
    canvas.scale(sc);
    void disc(Offset c, double r, Color color, double a) {
      canvas.drawCircle(c, r, Paint()..shader = ui.Gradient.radial(c, r, [color.withValues(alpha: a), color.withValues(alpha: 0)], const [0, 1]));
    }

    disc(Offset(-0.288 * W, 0.216 * W), 0.181 * W, AppColors.accent, 0.16 * 0.9);
    disc(Offset(0.288 * W, -0.240 * W), 0.181 * W, AppColors.gold, 0.16 * 0.9);
    disc(Offset.zero, 0.432 * W, AppColors.primary, 0.30 * 0.9);
    disc(Offset(0, -0.072 * W), 0.243 * W, AppColors.gold, 0.17 * 0.9);
    canvas.restore();
    // blob shadow on the floor (plane 1.1 x 0.75 m, alpha .55 * (1-d)^2)
    _paintShadow(canvas, size);
    final img = s._image;
    if (img != null) {
      canvas.drawImageRect(
        img,
        Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
        rect,
        Paint()
          ..filterQuality = FilterQuality.medium
          ..isAntiAlias = true,
      );
    }
    canvas.restore();
  }

  void _paintShadow(Canvas canvas, Size size) {
    final rig = avatar.rig;
    if (rig == null) return;
    final z0 = rig.root.position.z;
    final scale = avatar.model != null ? avatar.framing('home').pos[2] / framings['home']!.pos[2] : 1.0;
    Offset? p(double x, double z) => projectPoint(s.cam, size, Vector3(x, 0.004, z + z0));
    final c = p(0, 0);
    if (c == null) return;
    final path = Path();
    const n = 24;
    var maxR = 0.0;
    for (var i = 0; i < n; i++) {
      final a = i / n * math.pi * 2;
      final q = p(math.cos(a) * 0.55 * scale, math.sin(a) * 0.375 * scale);
      if (q == null) return;
      maxR = math.max(maxR, (q - c).distance);
      i == 0 ? path.moveTo(q.dx, q.dy) : path.lineTo(q.dx, q.dy);
    }
    path.close();
    const col = Color.fromRGBO(8, 12, 10, 1);
    final stops = [0.0, 0.25, 0.5, 0.75, 1.0];
    final colors = [for (final d in stops) col.withValues(alpha: 0.55 * math.pow(1 - d, 2).toDouble())];
    // approximate the elliptical falloff by scaling a circular gradient to the projected ellipse
    final b = path.getBounds();
    final m = Float64List.fromList([b.width / 2, 0, 0, 0, 0, b.height / 2, 0, 0, 0, 0, 1, 0, c.dx, c.dy, 0, 1]);
    canvas.drawPath(path, Paint()..shader = ui.Gradient.radial(Offset.zero, 1, colors, stops, TileMode.clamp, m));
  }

  @override
  bool shouldRepaint(covariant _StagePainter old) => true;
}

/// Projects a world point with the stage camera (same model as the renderer). Null when behind the camera.
Offset? projectPoint(Camera cam, Size size, Vector3 p) {
  final f = (cam.target - cam.position).normalized();
  final r = f.cross(Vector3(0, 1, 0)).normalized();
  final u = r.cross(f);
  final d = p - cam.position;
  final vz = d.dot(f);
  if (vz <= cam.near) return null;
  final focal = 1 / math.tan(cam.fovDeg * math.pi / 180 / 2);
  final aspect = size.width / size.height;
  final iw = 1 / vz;
  return Offset(size.width / 2 + d.dot(r) * focal / aspect * iw * size.width / 2, size.height / 2 - d.dot(u) * focal * iw * size.height / 2);
}
