// Welcome: AARIZ turns to face the user, waves, greets in English and Urdu, then
// asks whether the user is a signer or a non-signer.
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../avatar/avatar_stage.dart';
import '../avatar/controller.dart';
import '../brand.dart';
import '../engine/avatar/timeline.dart';
import '../nav.dart';
import '../services/speech.dart';
import '../state/app_state.dart';
import '../state/splash.dart';
import '../theme.dart';
import '../ui/chrome.dart';
import '../ui/kit.dart';

/// A friendly wave: a greeting gesture, NOT a sign-language translation.
final SignDef waveDef = {
  'id': 'GESTURE-WAVE',
  'gloss': '',
  'kind': 'gesture',
  'keys': [
    {
      'R': {
        'hs': 'openB',
        'loc': 'neutralHigh',
        'off': [0.12, 0.1, -0.02],
        'palm': 'fwd',
        'fing': 'up',
      },
      'face': {'mouth': 'smile', 'brows': 0.35},
    },
    {
      'd': 230,
      'R': {'fing': 'up-in'},
    },
    {
      'd': 230,
      'R': {'fing': 'up-out'},
    },
    {
      'd': 230,
      'R': {'fing': 'up-in'},
    },
    {
      'd': 230,
      'R': {'fing': 'up-out'},
    },
    {
      'd': 220,
      'R': {'fing': 'up'},
      'face': {'mouth': 'smile', 'brows': 0.15},
    },
  ],
};

class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key});
  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> with TickerProviderStateMixin {
  String framing = 'hero';
  String? chosen;
  late final AnimationController bubble = AnimationController(vsync: this, duration: const Duration(milliseconds: 600));
  late final AnimationController sheet = AnimationController(vsync: this, duration: const Duration(milliseconds: 600));
  final Completer<void> _ready = Completer<void>();
  bool _alive = true;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _wait(int ms) => Future<void>.delayed(Duration(milliseconds: AppScope.read(context).reducedMotion ? 0 : ms));

  Future<void> _show(AnimationController c) async {
    if (AppScope.read(context).reducedMotion) {
      c.value = 1;
    } else {
      c.animateTo(1, curve: Curves.easeOutCubic);
    }
  }

  Future<void> _run() async {
    await _ready.future;
    if (!_alive) return;
    final reduced = AppScope.read(context).reducedMotion;
    avatar.prepareEntrance();
    await SplashSignal.whenGone;
    if (!_alive) return;
    await _wait(250);
    await avatar.entrance(reduced: reduced, duration: 2.0);
    if (!_alive) return;
    setState(() => framing = 'greet');
    avatar.play([PlayItem(kind: 'sign', def: waveDef, label: '')]);
    _show(bubble);
    await _wait(1500);
    if (_alive) _show(sheet);
  }

  @override
  void dispose() {
    _alive = false;
    avatar.finishEntrance();
    bubble.dispose();
    sheet.dispose();
    super.dispose();
  }

  void _choose(String mode) {
    final app = context.app;
    setState(() => chosen = mode);
    app.update({'userMode': mode});
    app.setOnboarded(true);
    Future<void>.delayed(Duration(milliseconds: app.reducedMotion ? 0 : 380), () {
      if (mounted) Nav.replaceAllWithTab(mode == 'signer' ? 'camera' : 'translate');
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final isRTL = app.isRTL;
    final hello = app.t('welcome.hello');
    final parts = hello.split(brand.avatarName);
    final before = parts.first, after = parts.length > 1 ? parts.sublist(1).join(brand.avatarName) : '';
    return Screen(
      brandHeader: true,
      right: const LangToggle(),
      scroll: false,
      nav: false,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
      children: [
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: LayoutBuilder(
                    builder: (context, c) => AvatarStage(
                      framing: framing,
                      tools: false,
                      height: c.maxHeight,
                      label: brand.avatarName,
                      onReady: () {
                        if (!_ready.isCompleted) _ready.complete();
                      },
                      children: [
                        Positioned(
                          top: 14,
                          left: 14,
                          right: 14,
                          child: AnimatedBuilder(
                            animation: bubble,
                            builder: (context, child) {
                              final v = Curves.easeOutCubic.transform(bubble.value);
                              return Opacity(
                                opacity: bubble.value,
                                child: Transform.translate(
                                  offset: Offset(0, -8 * (1 - v)),
                                  child: Transform.scale(scale: 0.98 + 0.02 * v, child: child),
                                ),
                              );
                            },
                            child: Semantics(liveRegion: true, child: _bubble(app, before, after, isRTL)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: AnimatedBuilder(
                  animation: sheet,
                  builder: (context, child) {
                    final v = Curves.easeOutCubic.transform(sheet.value);
                    return Opacity(
                      opacity: sheet.value,
                      child: Transform.translate(offset: Offset(0, 320 * (1 - v)), child: child),
                    );
                  },
                  child: _sheet(app),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _bubble(AppState app, String before, String after, bool isRTL) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 340),
          child: Glass(
            strong: true,
            radius: 20,
            color: const Color.fromRGBO(34, 42, 37, 0.9),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            child: Stack(
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Semantics(
                      header: true,
                      child: T(
                        '',
                        weight: 'bold',
                        size: 18,
                        spans: [
                          tspan(before, weight: 'bold', size: 18),
                          tspan(brand.avatarName, weight: 'extrabold', size: 18, color: AppColors.gold),
                          tspan(after, weight: 'bold', size: 18),
                        ],
                      ),
                    ),
                    T(app.t('welcome.helloUr'), urdu: true, size: 16, color: AppColors.primaryText, textAlign: TextAlign.right),
                    T(app.t('welcome.help'), size: 13.5, color: AppColors.textMuted, textAlign: isRTL ? TextAlign.right : TextAlign.left),
                  ],
                ),
                Positioned(
                  top: -6,
                  right: isRTL ? null : -10,
                  left: isRTL ? -10 : null,
                  child: Semantics(
                    button: true,
                    label: app.t('common.hearAariz'),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        tap();
                        speak(
                          app.lang == 'ur' ? '${app.t('welcome.helloUr')} ${app.t('welcome.help')}' : '${app.t('welcome.hello')} ${app.t('welcome.help')}',
                          app.lang == 'ur' ? 'ur-PK' : 'en-US',
                        );
                      },
                      child: SizedBox(width: 34, height: 34, child: Icon(LucideIcons.volume2, size: 17, color: AppColors.textMuted)),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        Transform.translate(
          offset: const Offset(0, -8),
          child: Transform.rotate(
            angle: 0.785398,
            child: Container(
              width: 15,
              height: 15,
              decoration: BoxDecoration(
                color: const Color.fromRGBO(34, 42, 37, 0.95),
                border: Border(
                  right: BorderSide(color: AppColors.glassLine),
                  bottom: BorderSide(color: AppColors.glassLine),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _sheet(AppState app) {
    return Glass(
      strong: true,
      borderRadius: const BorderRadius.only(topLeft: Radius.circular(Radii.xl), topRight: Radius.circular(Radii.xl)),
      color: const Color.fromRGBO(30, 36, 32, 0.96),
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 38,
              height: 4,
              margin: const EdgeInsets.only(bottom: 14),
              decoration: BoxDecoration(color: AppColors.glassLineStrong, borderRadius: BorderRadius.circular(2)),
            ),
          ),
          Semantics(
            header: true,
            child: T(app.t('welcome.choose'), weight: 'bold', size: 17, textAlign: TextAlign.center),
          ),
          T(app.t('welcome.chooseHint'), size: 13, color: AppColors.textFaint, textAlign: TextAlign.center),
          const SizedBox(height: 14),
          ModeButtons(onChoose: _choose, chosen: chosen),
          const SizedBox(height: 14),
          Center(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                app.setOnboarded(true);
                Nav.replaceAllWithTab('home');
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: T(app.t('common.skip'), weight: 'semibold', size: 13.5, color: AppColors.textMuted),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
