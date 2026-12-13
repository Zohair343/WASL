// Opening: the WASL logo turns over (3D) to وصل and back, with ripple rings and a
// soft emerald glow; ~3.4 s on first launch, ~1.1 s afterwards, a plain fade with
// reduced motion. Tap to skip.
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart' show Ticker;

import '../brand.dart';
import '../state/app_state.dart';
import '../state/splash.dart';
import '../theme.dart';
import 'kit.dart';

/// Piecewise-linear interpolation over keyframes (like Animated.interpolate).
double _interp(double x, List<double> input, List<double> output) {
  if (x <= input.first) return output.first;
  for (var i = 1; i < input.length; i++) {
    if (x <= input[i]) {
      final u = (x - input[i - 1]) / (input[i] - input[i - 1]);
      return output[i - 1] + (output[i] - output[i - 1]) * u;
    }
  }
  return output.last;
}

class BrandSplash extends StatefulWidget {
  const BrandSplash({super.key});
  @override
  State<BrandSplash> createState() => _BrandSplashState();
}

class _BrandSplashState extends State<BrandSplash> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  Duration _elapsed = Duration.zero;
  bool _visible = true;
  bool _leaving = false;
  double _leaveMs = 0;
  late int _duration;
  late String _variant;
  bool _inited = false;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick)..start();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_inited) return;
    _inited = true;
    final app = AppScope.read(context);
    _variant = app.reducedMotion ? 'still' : (app.onboarded ? 'quick' : 'full');
    _duration = {'full': 3400, 'quick': 1150, 'still': 700}[_variant]!;
  }

  void _tick(Duration d) {
    final ms = d.inMicroseconds / 1000;
    if (!_leaving && ms >= _duration) _leave();
    if (_leaving) {
      _leaveMs = ms - _leaveStart;
      if (_leaveMs >= 650) {
        _ticker.stop();
        setState(() => _visible = false);
        return;
      }
    }
    setState(() => _elapsed = d);
  }

  double _leaveStart = 0;
  void _leave() {
    if (_leaving) return;
    _leaving = true;
    _leaveStart = _elapsed.inMicroseconds / 1000;
    SplashSignal.markGone();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return const SizedBox.shrink();
    final app = context.app;
    final width = MediaQuery.sizeOf(context).width;
    final ms = _elapsed.inMicroseconds / 1000;
    final t = (ms / _duration).clamp(0.0, 1.0).toDouble();
    final full = _variant == 'full';
    final markW = math.min(width * 0.74, 400.0);
    final markH = markW * (1034 / 2986);
    final enOpacity = full ? _interp(t, [0, 0.16, 0.32, 0.45, 0.62, 0.78, 1], [0, 1, 1, 0, 0, 1, 1]) : _interp(t, [0, 0.6, 1], [0, 1, 1]);
    final enRot = full ? _interp(t, [0, 0.16, 0.32, 0.45, 0.62, 0.78, 1], [-75, 0, 0, 90, -90, 0, 0]) * math.pi / 180 : 0.0;
    final enScale = _interp(t, [0, 0.16, 1], [0.92, 1, 1]);
    final urOpacity = full ? _interp(t, [0, 0.36, 0.48, 0.6, 0.72, 1], [0, 0, 1, 1, 0, 0]) : 0.0;
    final urRot = full ? _interp(t, [0, 0.36, 0.48, 0.6, 0.72, 1], [-90, -90, 0, 0, 90, 90]) * math.pi / 180 : 0.0;
    final fade = _leaving ? 1 - const Cubic(0.215, 0.61, 0.355, 1).transform((_leaveMs / 650).clamp(0.0, 1.0).toDouble()) : 1.0;
    Matrix4 persp(double a) => Matrix4.identity()
      ..setEntry(3, 2, 1 / 900)
      ..rotateY(a);
    final ringColors = [AppColors.primaryText, AppColors.gold, AppColors.accentText];
    return Positioned.fill(
      child: Opacity(
        opacity: fade,
        child: Semantics(
          label: '${brand.appName} — ${brand.appNameUrdu}',
          image: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _leave,
            child: Container(
              color: AppColors.background,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  // soft glow
                  IgnorePointer(
                    child: Container(
                      width: width * 1.3,
                      height: width * 1.3,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: [AppColors.primary.withValues(alpha: 0.4), AppColors.gold.withValues(alpha: 0.08), AppColors.gold.withValues(alpha: 0)],
                          stops: const [0, 0.5, 1],
                        ),
                      ),
                    ),
                  ),
                  if (!app.reducedMotion)
                    for (var i = 0; i < 3; i++) _ring(ms, i, markW, ringColors[i]),
                  Opacity(
                    opacity: enOpacity.clamp(0.0, 1.0),
                    child: Transform(
                      alignment: Alignment.center,
                      transform: persp(enRot)..scaleByDouble(enScale, enScale, 1, 1),
                      child: Image.asset('assets/brand/wasl-logo.webp', width: markW, height: markH, fit: BoxFit.contain),
                    ),
                  ),
                  if (full)
                    Transform.translate(
                      offset: const Offset(0, -20),
                      child: Opacity(
                        opacity: urOpacity.clamp(0.0, 1.0),
                        child: Transform(
                          alignment: Alignment.center,
                          transform: persp(urRot),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 26),
                            child: GradientText(
                              brand.appNameUrdu,
                              colors: [const Color(0xFFD2693F), const Color(0xFFD0903F), const Color(0xFF5BA66F), const Color(0xFF2F9A74)],
                              style: const TextStyle(fontFamily: Fonts.urdu, fontSize: 86, height: 190 / 86, leadingDistribution: TextLeadingDistribution.even),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _ring(double ms, int i, double markW, Color color) {
    // loop: delay i*1300, then 3900 ms bezier(.2,.6,.3,1), repeating (cycle = delay + 3900 each loop)
    final cycle = i * 1300 + 3900.0;
    final t = ms % cycle;
    final x = t < i * 1300 ? 0.0 : const Cubic(0.2, 0.6, 0.3, 1).transform(((t - i * 1300) / 3900).clamp(0.0, 1.0).toDouble());
    final op = _interp(x, [0, 0.18, 1], [0, 0.75, 0]);
    final scale = 0.45 + (2.1 - 0.45) * x;
    final size = markW * 0.7;
    return IgnorePointer(
      child: Opacity(
        opacity: op,
        child: Transform.scale(
          scale: scale,
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: color.withValues(alpha: 0x8C / 255), width: 1.5),
            ),
          ),
        ),
      ),
    );
  }
}
