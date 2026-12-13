// Boots the real app and writes PNG screenshots of each screen to $SHOTS_DIR (default /tmp/shots).
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wasl/app.dart';
import 'package:wasl/nav.dart';
import 'package:wasl/state/app_state.dart';
import 'package:wasl/state/splash.dart';

final GlobalKey _shotKey = GlobalKey();
final String _dir = Platform.environment['SHOTS_DIR'] ?? '/tmp/shots';

Future<void> settle(WidgetTester t, {int ms = 600}) async {
  for (var i = 0; i < ms ~/ 50; i++) {
    await t.pump(const Duration(milliseconds: 50));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
  }
}

Future<void> shot(WidgetTester t, String name) async {
  await t.runAsync(() async {
    final boundary = _shotKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final img = await boundary.toImage(pixelRatio: 2);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    Directory(_dir).createSync(recursive: true);
    File('$_dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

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

void main() {
  testWidgets('screens', (t) async {
    await t.runAsync(loadFonts);
    TestWidgetsFlutterBinding.ensureInitialized();
    await t.binding.setSurfaceSize(const Size(390, 844));
    t.view.devicePixelRatio = 2;
    SharedPreferences.setMockInitialValues({'wasl.v1.onboarded': 'true', if (Platform.environment['LANG_UR'] == '1') 'wasl.v1.settings': '{"uiLang":"ur"}'});
    SplashSignal.reset();
    late AppState state;
    await t.runAsync(() async => state = await AppState.create());
    await t.pumpWidget(
      RepaintBoundary(
        key: _shotKey,
        child: WaslApp(state: state),
      ),
    );
    await settle(t, ms: 3000);
    await shot(t, '01_home');
    for (final e in [('camera', '02_camera'), ('translate', '03_translate'), ('settings', '04_settings')]) {
      Nav.goTab(e.$1);
      await settle(t, ms: 800);
      await shot(t, e.$2);
    }
    Nav.goTab('translate', text: 'What is your name?');
    await settle(t, ms: 2500);
    await shot(t, '05_translate_result');
    for (final p in [
      '/dictionary',
      '/learn',
      '/learn/greetings',
      '/learn/quiz',
      '/saved',
      '/history',
      '/about',
      '/languages',
      '/avatar',
      '/service',
      '/sign/HELLO',
    ]) {
      Nav.push(p);
      await settle(t, ms: 1200);
      await shot(t, 'r${p.replaceAll('/', '_')}');
      Nav.key.currentState!.pop();
      await settle(t, ms: 400);
    }
  }, timeout: const Timeout(Duration(minutes: 8)));
}
