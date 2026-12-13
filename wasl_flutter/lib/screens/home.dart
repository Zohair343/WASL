// Home: AARIZ front and centre, the two communication modes, Explore orb.
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../avatar/avatar_stage.dart';
import '../avatar/controller.dart';
import '../engine/avatar/timeline.dart';
import '../nav.dart';
import '../state/app_state.dart';
import '../state/splash.dart';
import '../ui/chrome.dart';
import '../ui/kit.dart';

final SignDef _waveSmall = {
  'id': 'GESTURE-WAVE-SMALL',
  'gloss': '',
  'kind': 'gesture',
  'keys': [
    {
      'R': {
        'hs': 'openB',
        'loc': 'neutralHigh',
        'off': [0.12, 0.08, -0.02],
        'palm': 'fwd',
        'fing': 'up',
      },
      'face': {'mouth': 'smile', 'brows': 0.3},
    },
    {
      'd': 240,
      'R': {'fing': 'up-in'},
    },
    {
      'd': 240,
      'R': {'fing': 'up-out'},
    },
    {
      'd': 220,
      'R': {'fing': 'up'},
      'face': {'mouth': 'smile', 'brows': 0},
    },
  ],
};

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _focusedPrev = false;
  bool _alive = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final focused = TickerMode.of(context);
    if (focused && !_focusedPrev) _onFocus();
    _focusedPrev = focused;
  }

  // like useFocusEffect: a small wave each time Home gains focus (not with reduced motion)
  void _onFocus() {
    final app = AppScope.read(context);
    if (app.reducedMotion) return;
    SplashSignal.whenGone.then(
      (_) => Future<void>.delayed(const Duration(milliseconds: 400), () {
        if (_alive && mounted && TickerMode.of(context) && avatar.ready) avatar.play([PlayItem(kind: 'sign', def: _waveSmall, label: '')]);
      }),
    );
  }

  @override
  void dispose() {
    _alive = false;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final height = MediaQuery.sizeOf(context).height;
    return Stack(
      children: [
        Screen(
          brandHeader: true,
          right: const LangToggle(),
          children: [
            Semantics(
              header: true,
              child: Padding(
                padding: const EdgeInsets.only(top: 2),
                child: T(
                  app.t('home.title'),
                  weight: 'bold',
                  size: app.isRTL ? 19 : 21,
                  style: TextStyle(letterSpacing: app.isRTL ? 0 : -0.3),
                  textAlign: app.isRTL ? TextAlign.right : TextAlign.left,
                ),
              ),
            ),
            AvatarStage(framing: 'home', tools: false, height: math.min(height * 0.38, 340)),
            ModeButtons(
              onChoose: (mode) {
                app.update({'userMode': mode});
                Nav.goTab(mode == 'signer' ? 'camera' : 'translate');
              },
            ),
          ],
        ),
        const Positioned.fill(child: ExploreOrb()),
      ],
    );
  }
}
