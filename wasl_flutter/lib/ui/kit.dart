// WASL UI kit: aura background, glass surfaces, buttons, chips, pastel mode
// buttons, the WASL <-> وصل coin lockup, language toggle.
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../brand.dart';
import '../state/app_state.dart';
import '../theme.dart';

void tap() {
  try {
    HapticFeedback.selectionClick();
  } catch (_) {}
}

bool _isArabicScript(String s) => RegExp('[؀-ۿ]').hasMatch(s);

/// Mirrors a directional glyph (chevrons, arrows) in right-to-left layouts.
class Flip extends StatelessWidget {
  const Flip({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Directionality.of(context) == TextDirection.rtl ? Transform.flip(flipX: true, child: child) : child;
}

// ---------------------------------------------------------------------------
// Text
class T extends StatelessWidget {
  const T(
    this.text, {
    super.key,
    this.weight = 'regular',
    this.size = 15,
    this.color,
    this.urdu,
    this.style,
    this.textAlign,
    this.maxLines,
    this.spans,
    this.onTap,
    this.semanticsLabel,
  });
  final String text;
  final String weight;
  final double size;
  final Color? color;
  final bool? urdu;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final List<InlineSpan>? spans;
  final VoidCallback? onTap;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final content = text + (spans?.map((s) => s is TextSpan ? (s.text ?? '') : '').join() ?? '');
    final isUrdu = urdu ?? _isArabicScript(content);
    final rtlContent = _isArabicScript(content);
    final base = typeStyle(size, weight, urdu: isUrdu, color: color ?? AppColors.text).merge(style);
    final w = Text.rich(
      TextSpan(text: spans == null ? text : null, children: spans),
      style: base,
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: maxLines != null ? TextOverflow.ellipsis : null,
      // paragraph direction follows the content (as in React Native), not the surrounding layout
      textDirection: rtlContent ? TextDirection.rtl : TextDirection.ltr,
      semanticsLabel: semanticsLabel,
    );
    return onTap == null ? w : GestureDetector(onTap: onTap, child: w);
  }
}

/// A nested styled run (used inside `T(spans: [...])`).
TextSpan tspan(String text, {String weight = 'regular', double size = 15, Color? color, bool urdu = false}) => TextSpan(
  text: text,
  style: typeStyle(size, weight, urdu: urdu, color: color ?? AppColors.text),
);

// ---------------------------------------------------------------------------
// Aura: the luminous, pulsating background. Five light layers breathe on one 5 s clock.
double _inOutSin(double x) => -(math.cos(math.pi * x) - 1) / 2;

/// One rise-and-fall every 5 s (2.5 s up, 2.5 s down), optionally phase-shifted.
double pulseAt(double ms, double phaseMs, bool reduced) {
  if (reduced) return 0.5;
  if (ms < phaseMs) return 0;
  final x = (ms - phaseMs) % 5000;
  return x < 2500 ? _inOutSin(x / 2500) : _inOutSin(1 - (x - 2500) / 2500);
}

class Aura extends StatefulWidget {
  const Aura({super.key});
  @override
  State<Aura> createState() => _AuraState();
}

class _AuraState extends State<Aura> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final ValueNotifier<double> _ms = ValueNotifier(0);
  @override
  void initState() {
    super.initState();
    _ticker = createTicker((d) => _ms.value = d.inMicroseconds / 1000)..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _ms.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = context.app.reducedMotion;
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(painter: _AuraPainter(_ms, reduced), size: Size.infinite),
      ),
    );
  }
}

class _AuraPainter extends CustomPainter {
  _AuraPainter(this.ms, this.reduced) : super(repaint: ms);
  final ValueListenable<double> ms;
  final bool reduced;

  void spot(Canvas c, double cx, double cy, double rx, double ry, Color color, double a, double opacity, {double fade = 0.7}) {
    final m = ellipseMatrix(rx, ry, cx, cy);
    c.drawRect(
      _bounds,
      Paint()
        ..shader = ui.Gradient.radial(
          Offset.zero,
          1,
          [color.withValues(alpha: a * opacity), color.withValues(alpha: 0), color.withValues(alpha: 0)],
          [0, fade, 1],
          TileMode.clamp,
          m,
        ),
    );
  }

  late Rect _bounds;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    _bounds = Offset.zero & size;
    final t = ms.value;
    final vmax = math.max(w, h);
    final pA = pulseAt(t, 0, reduced), pB = pulseAt(t, 1250, reduced);
    final pC1 = pulseAt(t, 0, reduced), pC2 = pulseAt(t, 1700, reduced), pC3 = pulseAt(t, 3300, reduced);
    canvas.drawRect(
      _bounds,
      Paint()
        ..shader = ui.Gradient.linear(Offset.zero, Offset(0, h), [const Color(0xFF152C24), AppColors.background, AppColors.backgroundDeep], const [0, 0.55, 1]),
    );
    void haze(double p, double cx, double cy, double r, Color color, double a) => spot(canvas, cx, cy, r, r, color, a, 0.25 + 0.75 * p, fade: 1);
    haze(pC1, vmax * 0.1, vmax * 0.05, vmax * 0.44, AppColors.auraEmerald, 0.62);
    haze(pC2, w - vmax * 0.03, h * 0.18 + vmax * 0.35, vmax * 0.3, AppColors.auraLilac, 0.5);
    haze(pC3, vmax * 0.1, h + vmax * 0.08, vmax * 0.25, AppColors.auraPeach, 0.46);
    void layer(double p, List<(double, double, double, double, Color, double)> spots) {
      canvas.save();
      final s = 1 + 0.2 * p;
      canvas.translate(w / 2, h / 2);
      canvas.scale(s);
      canvas.translate(-w / 2, -h / 2);
      // keep the covered area full-screen after scaling
      final op = 0.28 + 0.72 * p;
      for (final sp in spots) {
        spot(canvas, sp.$1, sp.$2, sp.$3, sp.$4, sp.$5, sp.$6, op);
      }
      canvas.restore();
    }

    layer(pA, [
      (w * 0.06, h * 0.04, w * 0.72, h * 0.54, AppColors.auraEmerald, 0.82),
      (w * 1.0, h * 0.44, w * 0.62, h * 0.48, AppColors.auraLilac, 0.66),
      (w * 0.5, h * 1.02, w * 0.9, h * 0.46, AppColors.auraTeal, 0.62),
    ]);
    layer(pB, [
      (w * 0.96, 0, w * 0.66, h * 0.48, AppColors.auraTeal, 0.64),
      (0, h, w * 0.86, h * 0.58, AppColors.auraPeach, 0.7),
      (w * 0.58, h * 0.6, w * 0.52, h * 0.4, AppColors.auraGold, 0.26),
    ]);
  }

  @override
  bool shouldRepaint(covariant _AuraPainter old) => old.reduced != reduced;
}

/// Matrix helper: unit-circle gradient scaled to an ellipse (rx, ry) centred at (cx, cy).
Float64List ellipseMatrix(double rx, double ry, double cx, double cy) => Float64List.fromList([rx, 0, 0, 0, 0, ry, 0, 0, 0, 0, 1, 0, cx, cy, 0, 1]);

/// Text filled with the WASL logo gradient.
class GradientText extends StatelessWidget {
  const GradientText(this.text, {super.key, required this.style, this.colors});
  final String text;
  final TextStyle style;
  final List<Color>? colors;
  @override
  Widget build(BuildContext context) {
    final stops = colors ?? logoGradient;
    return ShaderMask(
      blendMode: BlendMode.srcIn,
      shaderCallback: (r) => LinearGradient(colors: stops).createShader(r),
      child: Text(
        text,
        style: style.copyWith(color: Colors.white),
        textAlign: TextAlign.center,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
class Glass extends StatelessWidget {
  const Glass({super.key, required this.child, this.strong = false, this.radius = Radii.lg, this.padding, this.color, this.margin, this.borderRadius});
  final Widget child;
  final bool strong;
  final double radius;
  final EdgeInsetsGeometry? padding, margin;
  final Color? color;
  final BorderRadius? borderRadius;

  @override
  Widget build(BuildContext context) {
    final br = borderRadius ?? BorderRadius.circular(radius);
    return Container(
      margin: margin,
      decoration: BoxDecoration(
        color: color ?? (strong ? AppColors.glassBaseStrong : AppColors.glassBase),
        border: Border.all(color: AppColors.glassLine),
        borderRadius: br,
      ),
      clipBehavior: Clip.antiAlias,
      foregroundDecoration: BoxDecoration(gradient: glassSheen, borderRadius: br),
      child: Stack(
        children: [
          Padding(padding: padding ?? EdgeInsets.zero, child: child),
          // the bright top edge
          Positioned.fill(
            child: IgnorePointer(
              child: FractionallySizedBox(
                alignment: Alignment.topCenter,
                widthFactor: 0.84,
                heightFactor: null,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: Container(height: 1, color: const Color.fromRGBO(255, 255, 255, 0.22)),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Press feedback wrapper (scale like RN's Pressable styles).
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.builder,
    this.onTap,
    this.onLongPress,
    this.scale = 0.98,
    this.semanticsLabel,
    this.semanticsButton = true,
    this.disabled = false,
    this.hit = 0,
  });
  final Widget Function(BuildContext, bool pressed) builder;
  final VoidCallback? onTap, onLongPress;
  final double scale;
  final String? semanticsLabel;
  final bool semanticsButton, disabled;
  final double hit;
  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;
  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null && !widget.disabled;
    Widget w = AnimatedScale(
      scale: _down && enabled ? widget.scale : 1,
      duration: const Duration(milliseconds: 90),
      child: widget.builder(context, _down && enabled),
    );
    if (widget.hit > 0) w = Padding(padding: EdgeInsets.all(widget.hit), child: w);
    w = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: enabled ? (_) => setState(() => _down = true) : null,
      onTapUp: enabled ? (_) => setState(() => _down = false) : null,
      onTapCancel: enabled ? () => setState(() => _down = false) : null,
      onTap: enabled ? widget.onTap : null,
      onLongPress: enabled ? widget.onLongPress : null,
      child: w,
    );
    return Semantics(
      button: widget.semanticsButton,
      enabled: enabled,
      label: widget.semanticsLabel,
      child: widget.hit > 0 ? Transform.translate(offset: Offset.zero, child: w) : w,
    );
  }
}

class PrimaryButton extends StatelessWidget {
  const PrimaryButton({super.key, this.label, this.icon, this.onTap, this.disabled = false, this.compact = false, this.semanticsLabel});
  final String? label;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool disabled, compact;
  final String? semanticsLabel;
  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: disabled ? 0.4 : 1,
      child: Pressable(
        semanticsLabel: semanticsLabel ?? label,
        disabled: disabled,
        onTap: () {
          tap();
          onTap?.call();
        },
        builder: (c, pressed) => Container(
          constraints: BoxConstraints(minHeight: compact ? 44 : 48),
          padding: const EdgeInsets.symmetric(horizontal: 20),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Radii.pill),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [const Color(0xFF3AA882), AppColors.primary, AppColors.primaryDeep],
            ),
            boxShadow: shadow(10, AppColors.auraEmerald),
          ),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Radii.pill),
              gradient: const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color.fromRGBO(255, 255, 255, 0.26), Color.fromRGBO(255, 255, 255, 0.04), Color.fromRGBO(255, 255, 255, 0)],
                stops: [0, 0.5, 0.52],
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (icon != null) Icon(icon, size: 19, color: AppColors.onPrimary),
                if (icon != null && label != null && label!.isNotEmpty) const SizedBox(width: 8),
                if (label != null && label!.isNotEmpty) T(label!, weight: 'bold', size: 14, color: AppColors.onPrimary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class GhostButton extends StatelessWidget {
  const GhostButton({super.key, this.label, this.icon, this.onTap, this.tone = 'default', this.disabled = false});
  final String? label;
  final IconData? icon;
  final VoidCallback? onTap;
  final String tone;
  final bool disabled;
  @override
  Widget build(BuildContext context) {
    final c = tone == 'danger'
        ? AppColors.danger
        : tone == 'green'
        ? AppColors.primaryText
        : AppColors.text;
    return Opacity(
      opacity: disabled ? 0.4 : 1,
      child: Pressable(
        semanticsLabel: label,
        disabled: disabled,
        onTap: () {
          tap();
          onTap?.call();
        },
        builder: (ctx, pressed) => Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: pressed ? AppColors.glassFillStrong : AppColors.glassFill,
            border: Border.all(color: AppColors.glassLine),
            borderRadius: BorderRadius.circular(Radii.pill),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) Icon(icon, size: 17, color: c),
              if (icon != null && label != null && label!.isNotEmpty) const SizedBox(width: 7),
              if (label != null && label!.isNotEmpty)
                Flexible(
                  child: T(label!, weight: 'semibold', size: 13.5, color: c),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class IconBtn extends StatelessWidget {
  const IconBtn({
    super.key,
    required this.icon,
    this.onTap,
    this.label,
    this.size = 44,
    this.color,
    this.active = false,
    this.filled = true,
    this.disabled = false,
    this.background,
  });
  final IconData icon;
  final VoidCallback? onTap;
  final String? label;
  final double size;
  final Color? color;
  final bool active, filled, disabled;
  final Color? background;
  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: disabled ? 0.35 : 1,
      child: Pressable(
        semanticsLabel: label,
        scale: 0.92,
        disabled: disabled,
        onTap: () {
          tap();
          onTap?.call();
        },
        builder: (c, pressed) => Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: pressed ? AppColors.glassFillStrong : (background ?? (filled ? AppColors.glassFill : null)),
            border: filled ? Border.all(color: AppColors.glassLine) : null,
          ),
          child: Icon(icon, size: size * 0.44, color: active ? AppColors.gold : (color ?? AppColors.textMuted)),
        ),
      ),
    );
  }
}

class DashedRRectPainter extends CustomPainter {
  DashedRRectPainter(this.color, this.radius);
  final Color color;
  final double radius;
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)).deflate(0.5));
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (final m in path.computeMetrics()) {
      var d = 0.0;
      while (d < m.length) {
        canvas.drawPath(m.extractPath(d, math.min(d + 3, m.length)), paint);
        d += 6;
      }
    }
  }

  @override
  bool shouldRepaint(covariant DashedRRectPainter old) => old.color != color;
}

class WChip extends StatelessWidget {
  const WChip({super.key, required this.label, this.onTap, this.active = false, this.playing = false, this.missing = false, this.spelled = false});
  final String label;
  final VoidCallback? onTap;
  final bool active, playing, missing, spelled;
  @override
  Widget build(BuildContext context) {
    Color bg = AppColors.glassFill, border = AppColors.glassLineStrong;
    if (active) {
      bg = AppColors.primary;
      border = Colors.transparent;
    }
    if (spelled) {
      bg = const Color.fromRGBO(227, 176, 75, 0.1);
      border = const Color.fromRGBO(227, 176, 75, 0.25);
    }
    if (missing) bg = Colors.transparent;
    if (playing) {
      border = AppColors.gold;
      bg = const Color.fromRGBO(227, 176, 75, 0.12);
    }
    final textColor = missing
        ? AppColors.textFaint
        : playing
        ? AppColors.gold
        : active
        ? AppColors.onPrimary
        : AppColors.text;
    final enabled = !missing && onTap != null;
    return Pressable(
      semanticsLabel: label,
      scale: 0.97,
      disabled: !enabled,
      onTap: enabled
          ? () {
              tap();
              onTap!();
            }
          : null,
      builder: (c, pressed) {
        final inner = Container(
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(Radii.pill),
            border: missing ? null : Border.all(color: border),
          ),
          child: T(label, weight: 'semibold', size: 13.5, color: textColor),
        );
        return missing ? CustomPaint(foregroundPainter: DashedRRectPainter(AppColors.glassLineStrong, 18), child: inner) : inner;
      },
    );
  }
}

class WBadge extends StatelessWidget {
  const WBadge({super.key, required this.label, this.tone = 'default', this.icon});
  final String label, tone;
  final IconData? icon;
  @override
  Widget build(BuildContext context) {
    final map = {
      'demo': (AppColors.gold, const Color.fromRGBO(227, 176, 75, 0.12)),
      'ok': (AppColors.primaryText, const Color.fromRGBO(43, 138, 103, 0.2)),
      'warm': (AppColors.accentText, const Color.fromRGBO(200, 85, 61, 0.16)),
      'default': (AppColors.textMuted, AppColors.glassFill),
    };
    final (fg, bg) = map[tone] ?? map['default']!;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(Radii.pill),
        border: Border.all(color: fg.withValues(alpha: 0.25)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 12, color: fg), const SizedBox(width: 5)],
          Flexible(
            child: T(label, weight: 'semibold', size: 11.5, color: fg),
          ),
        ],
      ),
    );
  }
}

class Notice extends StatelessWidget {
  const Notice({super.key, this.text, this.tone = 'warning', this.icon, this.child});
  final String? text, tone;
  final IconData? icon;
  final Widget? child;
  @override
  Widget build(BuildContext context) {
    final fg = tone == 'error'
        ? AppColors.danger
        : tone == 'info'
        ? AppColors.primaryText
        : AppColors.warning;
    final bg = tone == 'error'
        ? AppColors.dangerBg
        : tone == 'info'
        ? const Color.fromRGBO(43, 138, 103, 0.14)
        : AppColors.warningBg;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(Radii.md),
        border: Border.all(color: fg.withValues(alpha: 0.19)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (icon != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(icon, size: 17, color: fg),
            ),
          if (icon != null) const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (text != null) T(text!, size: 13.5, color: fg),
                if (child != null) child!,
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Signer / Non-Signer: identical pastel buttons (icon tile + one word)
class ModeButtons extends StatelessWidget {
  const ModeButtons({super.key, required this.onChoose, this.chosen});
  final void Function(String) onChoose;
  final String? chosen;
  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final items = [('signer', LucideIcons.camera, app.t('mode.signer')), ('nonSigner', LucideIcons.keyboard, app.t('mode.nonSigner'))];
    return Semantics(
      label: app.t('welcome.choose'),
      child: Row(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const SizedBox(width: 12),
            Expanded(
              child: _ModeBtn(mode: items[i].$1, icon: items[i].$2, label: items[i].$3, chosen: chosen == items[i].$1, onChoose: onChoose),
            ),
          ],
        ],
      ),
    );
  }
}

class _ModeBtn extends StatelessWidget {
  const _ModeBtn({required this.mode, required this.icon, required this.label, required this.chosen, required this.onChoose});
  final String mode, label;
  final IconData icon;
  final bool chosen;
  final void Function(String) onChoose;
  @override
  Widget build(BuildContext context) {
    return AnimatedScale(
      scale: chosen ? 1.02 : 1,
      duration: const Duration(milliseconds: 120),
      child: Pressable(
        semanticsLabel: label,
        onTap: () {
          tap();
          onChoose(mode);
        },
        builder: (c, pressed) => Opacity(
          opacity: pressed ? 0.94 : 1,
          child: Container(
            constraints: const BoxConstraints(minHeight: 64),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              gradient: LinearGradient(begin: const Alignment(-1, -0.8), end: const Alignment(1, 0.8), colors: pastelColors, stops: pastelStops),
              border: Border.all(color: Color.fromRGBO(255, 255, 255, chosen ? 0.95 : 0.6)),
              boxShadow: shadow(10, const Color(0xFFCBB2F3)),
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned(
                  left: 0,
                  right: 0,
                  top: -10,
                  child: FractionallySizedBox(widthFactor: 0.8, child: Container(height: 1, color: const Color.fromRGBO(255, 255, 255, 0.55))),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(color: AppColors.charcoal, borderRadius: BorderRadius.circular(11)),
                      child: Icon(icon, size: 19, color: const Color(0xFFF3EDE1)),
                    ),
                    const SizedBox(width: 10),
                    // English labels shrink slightly instead of wrapping (as they fit on one line in the original);
                    // longer Urdu labels wrap onto two lines.
                    Flexible(
                      child: RegExp('[\u0600-\u06FF]').hasMatch(label)
                          ? T(label, weight: 'bold', size: 15, color: AppColors.charcoal, maxLines: 2, textAlign: TextAlign.center)
                          : FittedBox(
                              fit: BoxFit.scaleDown,
                              child: T(label, weight: 'bold', size: 15, color: AppColors.charcoal, maxLines: 1, textAlign: TextAlign.center),
                            ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// WASL <-> وصل coin: rests ~9 s on a side, turns over (little toss at mid-flip), lands on the
// 10 s mark. A light glint sweeps each side once per cycle and a soft green glow breathes behind it.
class Lockup extends StatefulWidget {
  const Lockup({super.key, this.onTap});
  final VoidCallback? onTap;
  @override
  State<Lockup> createState() => _LockupState();
}

class _LockupState extends State<Lockup> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final ValueNotifier<double> _ms = ValueNotifier(0);
  @override
  void initState() {
    super.initState();
    _ticker = createTicker((d) => _ms.value = d.inMicroseconds / 1000)..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _ms.dispose();
    super.dispose();
  }

  static double _cubicInOut(double x) => x < 0.5 ? 4 * x * x * x : 1 - math.pow(-2 * x + 2, 3).toDouble() / 2;

  /// spin value 0..2 over a 20 s cycle: a flip every 10 s (1.2 s each).
  static double _spin(double ms) {
    final t = ms % 20000;
    if (t < 8800) return 0;
    if (t < 10000) return _cubicInOut((t - 8800) / 1200);
    if (t < 18800) return 1;
    return 1 + _cubicInOut((t - 18800) / 1200);
  }

  static double _glint(double ms, double start) {
    final t = (ms - start) % 20000;
    if (ms < start || t > 1800) return 0;
    return Curves.fastOutSlowIn.transform(t / 1800) * 0 + const Cubic(0.4, 0, 0.2, 1).transform(t / 1800);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final reduced = app.reducedMotion;
    return Semantics(
      button: true,
      label: '${brand.appName} ${brand.appNameUrdu} — ${app.t('nav.home')}',
      child: GestureDetector(
        onTap: widget.onTap,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: SizedBox(
            width: 80,
            height: 34,
            child: ValueListenableBuilder<double>(
              valueListenable: _ms,
              builder: (context, ms, _) {
                final spin = reduced ? 0.0 : _spin(ms);
                final front = spin * math.pi; // 0..2π
                final back = front + math.pi;
                final pop = reduced ? 1.0 : 1 + 0.14 * math.sin(math.pi * (spin % 1)).abs() * 1.0;
                final glow = reduced ? 0.4 : _inOutSin(((ms % 5000) / 2500).clamp(0, 2).toDouble() <= 1 ? (ms % 5000) / 2500 : 2 - (ms % 5000) / 2500);
                final gOp = 0.18 + (0.85 - 0.18) * glow;
                return Transform.scale(
                  scale: pop,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned(
                        left: -35,
                        top: -28,
                        width: 150,
                        height: 90,
                        child: IgnorePointer(
                          child: Opacity(
                            opacity: gOp.clamp(0.0, 1.0),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: RadialGradient(
                                  colors: [
                                    AppColors.auraEmerald.withValues(alpha: 0.55),
                                    AppColors.auraEmerald.withValues(alpha: 0.18),
                                    AppColors.auraEmerald.withValues(alpha: 0),
                                  ],
                                  stops: const [0, 0.55, 1],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      _face(
                        front,
                        glint: reduced ? 0 : _glint(ms, 1400),
                        child: Image.asset('assets/brand/wasl-logo-small.webp', width: 56, height: 19.4, fit: BoxFit.contain),
                      ),
                      _face(
                        back,
                        glint: reduced ? 0 : _glint(ms, 11400),
                        child: Transform.translate(
                          offset: const Offset(0, -2),
                          child: GradientText(
                            brand.appNameUrdu,
                            style: const TextStyle(fontFamily: Fonts.urdu, fontSize: 17, height: 2.0, leadingDistribution: TextLeadingDistribution.even),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _face(double angle, {required double glint, required Widget child}) {
    final c = math.cos(angle);
    if (c <= 0) return const SizedBox.shrink(); // backface hidden
    final m = Matrix4.identity()
      ..setEntry(3, 2, 1 / 520)
      ..rotateY(angle);
    return Positioned.fill(
      child: Transform(
        alignment: Alignment.center,
        transform: m,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFFFFDF6), Color(0xFFF4E7C8)]),
            border: Border.all(color: const Color.fromRGBO(255, 255, 255, 0.4)),
            boxShadow: shadow(6, AppColors.auraEmerald),
          ),
          clipBehavior: Clip.antiAlias,
          alignment: Alignment.center,
          child: Stack(
            alignment: Alignment.center,
            children: [
              child,
              Positioned.fill(
                child: IgnorePointer(
                  child: Transform.translate(
                    offset: Offset(-60 + (110 + 60) * glint, 0),
                    child: Transform(
                      transform: Matrix4.skewX(-0.32),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Opacity(
                          opacity: glint > 0 ? 1 : 0,
                          child: Container(
                            width: 38,
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                colors: [Color.fromRGBO(255, 255, 255, 0), Color.fromRGBO(255, 255, 255, 0.85), Color.fromRGBO(255, 255, 255, 0)],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class LangToggle extends StatelessWidget {
  const LangToggle({super.key});
  @override
  Widget build(BuildContext context) {
    final app = context.app;
    return Semantics(
      label: 'Interface language',
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: AppColors.glassFill,
          borderRadius: BorderRadius.circular(Radii.pill),
          border: Border.all(color: AppColors.glassLine),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final e in [('en', 'EN'), ('ur', 'اردو')]) ...[
              if (e.$1 == 'ur') const SizedBox(width: 2),
              Builder(
                builder: (context) {
                  final on = app.lang == e.$1;
                  return Semantics(
                    selected: on,
                    inMutuallyExclusiveGroup: true,
                    button: true,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        tap();
                        app.update({'uiLang': e.$1});
                      },
                      child: Container(
                        constraints: const BoxConstraints(minWidth: 44),
                        height: 32,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        alignment: Alignment.center,
                        decoration: on
                            ? BoxDecoration(
                                borderRadius: BorderRadius.circular(Radii.pill),
                                gradient: LinearGradient(colors: [const Color(0xFF3AA882), AppColors.primaryDeep]),
                                boxShadow: shadow(6, AppColors.auraEmerald),
                              )
                            : null,
                        child: Transform.translate(
                          offset: Offset(0, e.$1 == 'ur' ? -2 : 0),
                          child: Text(
                            e.$2,
                            style: e.$1 == 'ur'
                                ? TextStyle(fontFamily: Fonts.urdu, fontSize: 13, height: 2.0, color: on ? AppColors.onPrimary : AppColors.textMuted)
                                : TextStyle(
                                    fontFamily: Fonts.sans,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12,
                                    color: on ? AppColors.onPrimary : AppColors.textMuted,
                                  ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}
