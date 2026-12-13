// Screenshots of first-launch welcome flow and the Urdu / RTL interface -> $SHOTS_DIR.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wasl/app.dart';
import 'package:wasl/engine/store.dart';
import 'package:wasl/nav.dart';
import 'package:wasl/state/app_state.dart';
import 'package:wasl/state/splash.dart';

final GlobalKey _k = GlobalKey();
final String _dir = Platform.environment['SHOTS_DIR'] ?? '/tmp/shots';

Future<void> loadFonts() async {
  Future<void> load(String family, List<String> files) async {
    final l = FontLoader(family);
    for (final f in files) {
      l.addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
    }
    await l.load();
  }

  final lucide = Directory('${Platform.environment['HOME']}/.pub-cache/hosted/pub.dev')
      .listSync()
      .firstWhere((e) => e.path.contains('lucide_icons_flutter-'))
      .path;
  await load('PlusJakartaSans', [
    for (final w in ['400Regular', '500Medium', '600SemiBold', '700Bold', '800ExtraBold']) 'assets/fonts/PlusJakartaSans_$w.ttf',
  ]);
  await load('NotoNastaliqUrdu', ['assets/fonts/NotoNastaliqUrdu_400Regular.ttf', 'assets/fonts/NotoNastaliqUrdu_700Bold.ttf']);
  await load('packages/lucide_icons_flutter/Lucide', ['$lucide/assets/lucide.ttf']);
  await load('MaterialIcons', ['/opt/sdk/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf']);
}

Future<void> pumpFor(WidgetTester t, int ms) async {
  for (var i = 0; i < ms ~/ 50; i++) {
    await t.pump(const Duration(milliseconds: 50));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 12)));
  }
}

Future<void> shot(WidgetTester t, String name) => t.runAsync(() async {
  final b = _k.currentContext!.findRenderObject() as RenderRepaintBoundary;
  final img = await b.toImage(pixelRatio: 2);
  Directory(_dir).createSync(recursive: true);
  File('$_dir/$name.png').writeAsBytesSync((await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
});

Future<AppState> boot(WidgetTester t, Map<String, Object> prefs) async {
  await t.binding.setSurfaceSize(const Size(390, 844));
  t.view.devicePixelRatio = 2;
  SharedPreferences.setMockInitialValues(prefs);
  Store.instance.debugForgetMemory();
  Nav.tab.value = 0;
  SplashSignal.reset();
  late AppState s;
  await t.runAsync(() async => s = await AppState.create());
  await t.pumpWidget(
    RepaintBoundary(
      key: _k,
      child: WaslApp(state: s),
    ),
  );
  return s;
}

void main() {
  testWidgets('welcome flow', (t) async {
    await t.runAsync(loadFonts);
    await boot(t, {});
    await pumpFor(t, 300);
    await shot(t, 'w0_splash');
    await pumpFor(t, 1500);
    await shot(t, 'w1_splash_turn');
    await pumpFor(t, 3000);
    await shot(t, 'w2_entrance');
    await pumpFor(t, 3500);
    await shot(t, 'w3_greet_sheet');
  }, timeout: const Timeout(Duration(minutes: 5)));

  testWidgets('urdu rtl', (t) async {
    await t.runAsync(loadFonts);
    await boot(t, {'wasl.v1.onboarded': 'true', 'wasl.v1.settings': '{"uiLang":"ur"}'});
    await pumpFor(t, 2800);
    await shot(t, 'u1_home');
    for (final e in [('translate', 'u2_translate'), ('settings', 'u3_settings'), ('camera', 'u4_camera')]) {
      Nav.goTab(e.$1);
      await pumpFor(t, 700);
      await shot(t, e.$2);
    }
    Nav.push('/learn');
    await pumpFor(t, 900);
    await shot(t, 'u5_learn');
  }, timeout: const Timeout(Duration(minutes: 5)));
}
