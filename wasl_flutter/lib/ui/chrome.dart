// App chrome: screen scaffold + header, floating navigation, Explore orb, toast, dialog.
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../nav.dart';
import '../state/app_state.dart';
import '../theme.dart';
import 'kit.dart';

const double navSpace = 104; // keep content clear of the floating nav

/// Screen scaffold: aura background, safe area, optional brand header or back header.
class Screen extends StatelessWidget {
  const Screen({
    super.key,
    required this.children,
    this.title,
    this.back = false,
    this.brandHeader = false,
    this.right,
    this.scroll = true,
    this.nav = true,
    this.navTab,
    this.contentPadding,
    this.aura = true,
  });
  final List<Widget> children;
  final String? title;
  final bool back, brandHeader, scroll, nav, aura;
  final Widget? right;
  final String? navTab;
  final EdgeInsets? contentPadding;

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final mq = MediaQuery.of(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final header = Padding(
      padding: EdgeInsets.only(top: mq.padding.top),
      child: Container(
        constraints: const BoxConstraints(minHeight: 60),
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
        child: Row(
          children: [
            if (back) ...[
              Semantics(
                button: true,
                label: app.t('common.back'),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Nav.back(context),
                  child: Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: AppColors.glassFill,
                      border: Border.all(color: AppColors.glassLine),
                    ),
                    child: Flip(child: Icon(LucideIcons.chevronLeft, size: 22, color: AppColors.text)),
                  ),
                ),
              ),
              const SizedBox(width: 10),
            ],
            if (brandHeader) ...[Lockup(onTap: () => Nav.goTab('home')), const SizedBox(width: 10)],
            if (title != null && title!.isNotEmpty)
              Expanded(
                child: Semantics(
                  header: true,
                  child: T(title!, weight: 'bold', size: 19, maxLines: 1, textAlign: rtl ? TextAlign.right : TextAlign.left),
                ),
              )
            else
              const Spacer(),
            if (right != null) ...[const SizedBox(width: 10), right!],
          ],
        ),
      ),
    );
    final bottomPad = (nav ? navSpace : 24) + math.max(mq.padding.bottom, 0.0).toDouble();
    final Widget body = scroll
        ? Expanded(
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.manual,
              padding: (contentPadding ?? const EdgeInsets.symmetric(horizontal: 18)).copyWith(bottom: bottomPad),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 16, children: children),
            ),
          )
        : Expanded(
            child: Padding(
              padding: (contentPadding ?? EdgeInsets.zero).copyWith(bottom: bottomPad),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
            ),
          );
    return Scaffold(
      backgroundColor: AppColors.background,
      resizeToAvoidBottomInset: true,
      body: Stack(
        children: [
          if (aura) const Positioned.fill(child: Aura()),
          Column(children: [header, body]),
          if (navTab != null) StaticNav(active: navTab!),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Floating navigation
class _TabMeta {
  const _TabMeta(this.icon, this.key, {this.warm = false});
  final IconData icon;
  final String key;
  final bool warm;
}

const _tabMeta = {
  'home': _TabMeta(LucideIcons.house, 'nav.home'),
  'camera': _TabMeta(LucideIcons.camera, 'nav.camera', warm: true),
  'translate': _TabMeta(LucideIcons.languages, 'nav.translate'),
  'settings': _TabMeta(LucideIcons.settings, 'nav.settings'),
};

class NavBar extends StatelessWidget {
  const NavBar({super.key, required this.items, required this.active, required this.onSelect});
  final List<String> items;
  final String active;
  final void Function(String name, bool focused) onSelect;
  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final mq = MediaQuery.of(context);
    // The directional layout already puts the first tab on the right in RTL, matching the original's reversed list.
    return Positioned(
      left: 0,
      right: 0,
      bottom: 14 + mq.padding.bottom,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Semantics(
          container: true,
          child: Container(
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              color: const Color.fromRGBO(18, 21, 19, 0.6),
              borderRadius: BorderRadius.circular(Radii.pill),
              border: Border.all(color: AppColors.glassLine),
              boxShadow: shadow(16),
            ),
            foregroundDecoration: BoxDecoration(gradient: glassSheen, borderRadius: BorderRadius.circular(Radii.pill)),
            child: IntrinsicWidth(
              child: Row(mainAxisSize: MainAxisSize.min, spacing: 2, children: [for (final name in items) _navItem(app, name, name == active)]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _navItem(AppState app, String name, bool focused) {
    final meta = _tabMeta[name]!;
    final label = app.t(meta.key);
    return Semantics(
      button: true,
      selected: focused,
      label: label,
      child: Pressable(
        scale: 0.96,
        semanticsButton: false,
        onTap: () {
          tap();
          onSelect(name, focused);
        },
        builder: (c, p) => Container(
          height: 50,
          constraints: const BoxConstraints(minWidth: 50),
          padding: EdgeInsets.symmetric(horizontal: focused ? 18 : 14),
          decoration: focused
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(Radii.pill),
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: meta.warm ? [const Color(0xFFD86A50), AppColors.rust] : [const Color(0xFF3AA882), AppColors.primaryDeep],
                  ),
                  boxShadow: shadow(8, AppColors.auraEmerald),
                )
              : null,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 8,
            children: [
              Icon(meta.icon, size: 21, color: focused ? const Color(0xFFF3EDE1) : (meta.warm ? AppColors.accentText : AppColors.textMuted)),
              if (focused) T(label, weight: 'semibold', size: 13.5, color: const Color(0xFFF3EDE1)),
            ],
          ),
        ),
      ),
    );
  }
}

/// The same bar on screens that live outside the tab shell. `active` = the tab to highlight.
class StaticNav extends StatelessWidget {
  const StaticNav({super.key, required this.active});
  final String active;
  @override
  Widget build(BuildContext context) => NavBar(items: Nav.tabNames, active: active, onSelect: (name, _) => Nav.goTab(name));
}

// ---------------------------------------------------------------------------
// Explore orb: a glowing orb half-hidden at the bottom; tap or pull up to bring
// Dictionary / Learn / Saved in on a shallow arc; pull down to put them away.
class _OrbOption {
  const _OrbOption(this.path, this.icon, this.key, this.x, this.y, this.color);
  final String path, key;
  final IconData icon;
  final double x, y;
  final Color color;
}

final _orbOptions = [
  _OrbOption('/dictionary', LucideIcons.bookOpen, 'home.dictionary', -104, 62, AppColors.primaryText),
  _OrbOption('/learn', LucideIcons.graduationCap, 'home.learn', 0, 84, AppColors.gold),
  _OrbOption('/saved', LucideIcons.star, 'home.saved', 104, 62, AppColors.accentText),
];
const double _travel = 20, _drag = 120, _orb = 76, _orbRest = 70;

class ExploreOrb extends StatefulWidget {
  const ExploreOrb({super.key});
  @override
  State<ExploreOrb> createState() => _ExploreOrbState();
}

class _ExploreOrbState extends State<ExploreOrb> with TickerProviderStateMixin {
  late final AnimationController p = AnimationController.unbounded(vsync: this, value: 0);
  late final Ticker _ticker;
  final ValueNotifier<double> _ms = ValueNotifier(0);
  late final AnimationController boost = AnimationController(vsync: this, duration: const Duration(milliseconds: 250));
  bool open = false, touching = false;
  double _start = 0;
  double _peekStartMs = 0;
  bool _wasIdle = false;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((d) => _ms.value = d.inMicroseconds / 1000)..start();
  }

  @override
  void dispose() {
    p.dispose();
    boost.dispose();
    _ticker.dispose();
    _ms.dispose();
    super.dispose();
  }

  bool get idle => !open && !touching;

  void settle(double to, [double velocity = 0]) {
    final reduced = AppScope.read(context).reducedMotion;
    setState(() => open = to == 1);
    if (reduced) {
      p.animateTo(to, duration: const Duration(milliseconds: 140));
      return;
    }
    p.animateWith(SpringSimulation(const SpringDescription(mass: 1, stiffness: 240, damping: 25), p.value, to, velocity));
  }

  // idle invitation: 5 px up + 3.5% swell + glow, settle, ~5 s pause (1.4 s lead-in)
  double _peek(double ms, bool reduced) {
    if (reduced || !idle) return 0;
    final t = ms - _peekStartMs;
    if (t < 1400) return 0;
    final x = (t - 1400) % (1700 + 1700 + 4200);
    final c = const Cubic(0.45, 0, 0.25, 1);
    if (x < 1700) return c.transform(x / 1700);
    if (x < 3400) return c.transform(1 - (x - 1700) / 1700);
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final reduced = app.reducedMotion;
    final mq = MediaQuery.of(context);
    final base = 14 + mq.padding.bottom;
    final nowIdle = idle;
    if (nowIdle && !_wasIdle) _peekStartMs = _ms.value;
    _wasIdle = nowIdle;
    const halo = _orb * 2.6;
    return AnimatedBuilder(
      animation: Listenable.merge([p, _ms, boost]),
      builder: (context, _) {
        final pv = p.value;
        final ms = _ms.value;
        final peek = _peek(ms, reduced);
        final breathe = reduced ? 0.0 : _inOutSin(((ms % 5000) / 2500) <= 1 ? (ms % 5000) / 2500 : 2 - (ms % 5000) / 2500);
        final rot1 = reduced ? 0.0 : (ms % 9000) / 9000 * 2 * math.pi;
        final rot2 = reduced ? 0.0 : -((ms % 13000) / 13000) * 2 * math.pi;
        final pc = pv.clamp(0.0, 1.0).toDouble();
        final orbY = -_travel * pv - 5 * peek;
        return Stack(
          children: [
            // soft aura behind the orb
            Positioned(
              bottom: base + _orbRest + _orb / 2 - 160,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Center(
                  child: Opacity(
                    opacity: (0.25 + 0.65 * pc).clamp(0.0, 1.0),
                    child: Container(
                      width: 320,
                      height: 320,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: [
                            AppColors.auraLilac.withValues(alpha: 0.45),
                            AppColors.auraTeal.withValues(alpha: 0.15),
                            AppColors.auraTeal.withValues(alpha: 0),
                          ],
                          stops: const [0, 0.5, 1],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            for (var i = 0; i < _orbOptions.length; i++) _option(context, app, i, pv, base),
            Positioned(
              bottom: base + _orbRest,
              left: 0,
              right: 0,
              child: Center(
                child: Semantics(
                  button: true,
                  expanded: open,
                  label: app.t('home.exploreMenu'),
                  onTap: () => settle(open ? 0 : 1),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanDown: (_) {
                      setState(() => touching = true);
                      boost.forward();
                      p.stop();
                      _start = p.value;
                    },
                    onPanUpdate: (d) {
                      _dragSum += d.delta;
                      p.value = (_start - _dragSum.dy / _drag).clamp(0.0, 1.0).toDouble();
                    },
                    onPanEnd: (d) {
                      final vy = d.velocity.pixelsPerSecond.dy / 1000;
                      final tapLike = _dragSum.dy.abs() < 6 && _dragSum.dx.abs() < 6;
                      setState(() => touching = false);
                      boost.reverse();
                      _dragSum = Offset.zero;
                      if (tapLike) {
                        tap();
                        settle(_start > 0.5 ? 0 : 1);
                        return;
                      }
                      final v = -vy / (_drag / 1000);
                      settle(vy.abs() > 0.3 ? (vy < 0 ? 1 : 0) : (p.value >= 0.5 ? 1 : 0), v);
                    },
                    onPanCancel: () {
                      final moved = _dragSum != Offset.zero;
                      setState(() => touching = false);
                      boost.reverse();
                      _dragSum = Offset.zero;
                      if (moved) settle(p.value >= 0.5 ? 1 : 0); // a plain tap is handled by onTap
                    },
                    onTap: () {
                      // a quick tap is delivered as onTap (no pan): toggle like the original
                      setState(() => touching = false);
                      boost.reverse();
                      tap();
                      settle(_start > 0.5 ? 0 : 1);
                    },
                    child: Transform.translate(
                      offset: Offset(0, orbY),
                      child: Transform.scale(
                        scale: 1 + 0.035 * peek,
                        child: SizedBox(
                          width: _orb,
                          height: _orb,
                          child: Stack(
                            clipBehavior: Clip.none,
                            alignment: Alignment.center,
                            children: [
                              // diffused halo
                              Positioned(
                                left: -(halo - _orb) / 2,
                                top: -(halo - _orb) / 2,
                                child: IgnorePointer(
                                  child: Opacity(
                                    opacity: (0.72 + (0.95 - 0.72) * peek + 0.05 * boost.value).clamp(0.0, 1.0),
                                    child: Transform.scale(
                                      scale: 1 + 0.14 * boost.value,
                                      child: Container(
                                        width: halo,
                                        height: halo,
                                        decoration: const BoxDecoration(
                                          shape: BoxShape.circle,
                                          gradient: RadialGradient(
                                            colors: [
                                              Color.fromRGBO(183, 156, 255, 0.7),
                                              Color.fromRGBO(111, 227, 198, 0.4),
                                              Color.fromRGBO(255, 174, 138, 0.2),
                                              Color.fromRGBO(255, 174, 138, 0),
                                            ],
                                            stops: [0.3, 0.5, 0.68, 1],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              Container(
                                width: _orb,
                                height: _orb,
                                decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: shadow(14, const Color(0xFFB79CFF))),
                                child: ClipOval(
                                  child: CustomPaint(painter: _OrbPainter(rot1, rot2, reduced ? 0.0 : breathe), size: const Size(_orb, _orb)),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Offset _dragSum = Offset.zero;

  static double _inOutSin(double x) => -(math.cos(math.pi * x) - 1) / 2;

  Widget _option(BuildContext context, AppState app, int i, double pv, double base) {
    final o = _orbOptions[i];
    final a = 0.16 + i * 0.07, b = math.min(1.0, 0.78 + i * 0.07);
    final q = ((pv - a) / (b - a)).clamp(0.0, 1.0).toDouble();
    return Positioned(
      bottom: base + _orbRest + _orb / 2 + _travel - 32 + o.y,
      left: 0,
      right: 0,
      child: IgnorePointer(
        ignoring: !open,
        child: Center(
          child: Opacity(
            opacity: q,
            child: Transform.translate(
              offset: Offset(q * o.x, (1 - q) * (o.y + 60)),
              child: Transform.scale(
                scale: 0.6 + 0.4 * q,
                child: Semantics(
                  button: true,
                  label: app.t(o.key),
                  child: Pressable(
                    semanticsButton: false,
                    scale: 0.96,
                    onTap: () {
                      tap();
                      Nav.push(o.path);
                      settle(0);
                    },
                    builder: (c, pressed) => Container(
                      width: 96,
                      height: 64,
                      decoration: BoxDecoration(
                        color: const Color.fromRGBO(18, 22, 20, 0.78),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: AppColors.glassLine),
                        boxShadow: shadow(10),
                      ),
                      foregroundDecoration: BoxDecoration(gradient: glassSheen, borderRadius: BorderRadius.circular(20)),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        spacing: 4,
                        children: [
                          Container(
                            width: 30,
                            height: 30,
                            decoration: BoxDecoration(color: o.color.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(10)),
                            child: Icon(o.icon, size: 18, color: o.color),
                          ),
                          T(app.t(o.key), weight: 'semibold', size: 12.5),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The glass sphere with light flowing inside (SVG viewBox 0..64 scaled to the orb size).
class _OrbPainter extends CustomPainter {
  _OrbPainter(this.rot1, this.rot2, this.breathe);
  final double rot1, rot2, breathe;

  Paint _rad(double cx, double cy, double r, List<Color> colors, List<double> stops, {double ry = 0}) {
    final m = ry > 0 ? Float64List.fromList([r, 0, 0, 0, 0, ry, 0, 0, 0, 0, 1, 0, cx, cy, 0, 1]) : null;
    return Paint()..shader = ui.Gradient.radial(m != null ? Offset.zero : Offset(cx, cy), m != null ? 1 : r, colors, stops, TileMode.clamp, m);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 64;
    canvas.scale(s);
    canvas.drawCircle(const Offset(32, 32), 32, _rad(32, 32, 34, const [Color(0xFF1B1F2B), Color(0xFF0B0D11), Color(0xFF0B0D11)], const [0, 0.82, 1]));
    Color c(String hex, double a) => Color(0xFF000000 | int.parse(hex.substring(1), radix: 16)).withValues(alpha: a);
    void flow(double rot, List<(double, double, double, String)> blobs) {
      canvas.save();
      canvas.translate(32, 32);
      canvas.rotate(rot);
      canvas.translate(-32, -32);
      for (final b in blobs) {
        canvas.drawCircle(
          const Offset(32, 32),
          34,
          _rad(b.$1, b.$2, b.$3, [c(b.$4, 1), c(b.$4, b.$4 == '#6FE3C6' ? 0.55 : 0.5), c(b.$4, 0)], const [0, 0.4, 0.74]),
        );
      }
      canvas.restore();
    }

    flow(rot1, const [(19.2, 20.5, 37, '#6FE3C6'), (48.6, 46.1, 33, '#B79CFF')]);
    flow(rot2, const [(46, 18, 36, '#FFAE8A'), (16.6, 48.6, 32, '#F59AC4')]);
    // luminous core (breathing)
    canvas.save();
    canvas.translate(32, 32);
    final cs = 0.92 + 0.18 * breathe;
    canvas.scale(cs);
    canvas.translate(-32, -32);
    final coreOp = 0.78 + 0.22 * breathe;
    canvas.drawCircle(
      const Offset(32, 32),
      11.5,
      _rad(
        32,
        32,
        11.5,
        [Colors.white.withValues(alpha: coreOp), c('#FFF6EE', 0.88 * coreOp), c('#FFC8B4', 0.38 * coreOp), c('#FFC8B4', 0)],
        const [0, 0.3, 0.66, 1],
      ),
    );
    canvas.restore();
    // glass: coloured rim light, top specular highlight, bright edge
    canvas.drawCircle(
      const Offset(32, 32),
      29.5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..color = c('#B79CFF', 0.5),
    );
    final spec = Path()..addOval(Rect.fromCenter(center: const Offset(20.5, 9), width: 44, height: 26));
    canvas.drawPath(
      spec,
      Paint()
        ..shader = ui.Gradient.radial(
          Offset.zero,
          1,
          [Colors.white.withValues(alpha: 0.72), Colors.white.withValues(alpha: 0)],
          const [0, 1],
          TileMode.clamp,
          Float64List.fromList([22, 0, 0, 0, 0, 13, 0, 0, 0, 0, 1, 0, 20.5, 7, 0, 1]),
        ),
    );
    canvas.drawCircle(
      const Offset(32, 32),
      31.5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = Colors.white.withValues(alpha: 0.42),
    );
  }

  @override
  bool shouldRepaint(covariant _OrbPainter old) => old.rot1 != rot1 || old.rot2 != rot2 || old.breathe != breathe;
}

// ---------------------------------------------------------------------------
class Toast extends StatelessWidget {
  const Toast({super.key});
  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final msg = app.toastMsg;
    if (msg == null) return const SizedBox.shrink();
    final mq = MediaQuery.of(context);
    return Positioned(
      left: 16,
      right: 16,
      bottom: navSpace + mq.padding.bottom,
      child: IgnorePointer(
        child: Semantics(
          liveRegion: true,
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
              decoration: BoxDecoration(
                color: const Color.fromRGBO(43, 52, 45, 0.96),
                border: Border.all(color: AppColors.glassLineStrong),
                borderRadius: BorderRadius.circular(Radii.pill),
                boxShadow: shadow(12),
              ),
              child: T(msg, weight: 'semibold', size: 13.5, textAlign: TextAlign.center),
            ),
          ),
        ),
      ),
    );
  }
}

class DialogAction {
  const DialogAction(this.label, this.onTap, {this.kind = 'ghost'});
  final String label;
  final VoidCallback onTap;
  final String kind; // primary | danger | ghost
}

/// Simple modal dialog (bottom-aligned card on a scrim), like the original.
Future<void> showWaslDialog(
  BuildContext context, {
  required String title,
  required Widget child,
  required List<DialogAction> Function(VoidCallback close) actions,
}) {
  return showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: AppColors.scrim,
    transitionDuration: const Duration(milliseconds: 180),
    transitionBuilder: (c, a, s, w) => FadeTransition(opacity: a, child: w),
    pageBuilder: (ctx, a, s) {
      void close() => Navigator.of(ctx).pop();
      final acts = actions(close);
      return SafeArea(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Material(
              color: Colors.transparent,
              child: Container(
                padding: const EdgeInsets.all(22),
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(Radii.xl),
                  border: Border.all(color: AppColors.glassLineStrong),
                  boxShadow: shadow(20),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Semantics(header: true, child: T(title, weight: 'bold', size: 18)),
                    const SizedBox(height: 10),
                    Flexible(child: SingleChildScrollView(child: child)),
                    const SizedBox(height: 18),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final act in acts)
                          act.kind == 'primary'
                              ? PrimaryButton(label: act.label, onTap: act.onTap, compact: true)
                              : GhostButton(label: act.label, onTap: act.onTap, tone: act.kind == 'danger' ? 'danger' : 'default'),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
