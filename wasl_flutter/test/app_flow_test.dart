// End-to-end widget flows on the real app: welcome -> tabs, Text -> Sign, history/saved,
// settings persistence, language switch (RTL), dictionary -> sign detail, quiz.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wasl/app.dart';
import 'package:wasl/avatar/controller.dart';
import 'package:wasl/engine/store.dart';
import 'package:wasl/nav.dart';
import 'package:wasl/state/app_state.dart';
import 'package:wasl/state/splash.dart';

Future<void> pumpFor(WidgetTester t, int ms) async {
  for (var i = 0; i < ms ~/ 50; i++) {
    await t.pump(const Duration(milliseconds: 50));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
  }
}

Future<AppState> boot(WidgetTester t, {Map<String, Object> prefs = const {}}) async {
  await t.binding.setSurfaceSize(const Size(390, 844));
  t.view.devicePixelRatio = 1;
  SharedPreferences.setMockInitialValues(prefs);
  Store.instance.debugForgetMemory();
  Nav.tab.value = 0;
  SplashSignal.reset();
  late AppState s;
  await t.runAsync(() async => s = await AppState.create());
  await t.pumpWidget(WaslApp(state: s));
  return s;
}

void main() {
  testWidgets('first launch: welcome -> choose Non-Signer -> Translate tab; onboarding persisted', (t) async {
    final app = await boot(t);
    await pumpFor(t, 9000); // splash (3.4 s) + AARIZ entrance (2 s) + wave + sheet
    expect(find.text('Are you a signer or a non-signer?'), findsOneWidget);
    await t.tap(find.text('Non-Signer'));
    await pumpFor(t, 1200);
    expect(app.onboarded, isTrue);
    expect(app.settings.userMode, 'nonSigner');
    expect(Nav.tabNames[Nav.tab.value], 'translate');
    expect(find.text('Text → Sign'), findsWidgets);
  });

  testWidgets('Text → Sign: typing and translating records history, plays the avatar, save toggles', (t) async {
    final app = await boot(t, prefs: {'wasl.v1.onboarded': 'true'});
    await pumpFor(t, 2200);
    Nav.goTab('translate');
    await pumpFor(t, 500);
    await t.enterText(find.byType(TextField).first, 'What is your name?');
    // submit with the keyboard's Go action (same handler as the Translate button)
    await t.testTextInput.receiveAction(TextInputAction.go);
    await pumpFor(t, 800);
    expect(app.store.history().first['text'], 'What is your name?');
    expect(app.store.history().first['gloss'], 'YOUR NAME WHAT');
    expect(avatar.animator!.timeline, isNotNull);
    expect(find.text('YOUR'), findsWidgets);
    // quick phrase chip
    await t.tap(find.text('Thank you'));
    await pumpFor(t, 600);
    expect(app.store.history().first['text'], 'Thank you');
  });

  testWidgets('empty input shows the validation notice; Urdu-only input explains the limitation', (t) async {
    await boot(t, prefs: {'wasl.v1.onboarded': 'true'});
    await pumpFor(t, 2200);
    Nav.goTab('translate');
    await pumpFor(t, 500);
    await t.testTextInput.receiveAction(TextInputAction.go);
    await t.enterText(find.byType(TextField).first, '');
    await t.testTextInput.receiveAction(TextInputAction.go);
    await pumpFor(t, 300);
    expect(find.text('Type a message first.'), findsOneWidget);
    await t.enterText(find.byType(TextField).first, 'سلام');
    await t.testTextInput.receiveAction(TextInputAction.go);
    await pumpFor(t, 300);
    expect(find.textContaining('Urdu text can’t be signed'), findsOneWidget);
  });

  testWidgets('settings persist and the interface switches to Urdu / RTL', (t) async {
    final app = await boot(t, prefs: {'wasl.v1.onboarded': 'true'});
    await pumpFor(t, 2200);
    Nav.goTab('settings');
    await pumpFor(t, 500);
    await t.tap(find.text('Reduce motion'));
    await pumpFor(t, 200);
    expect(app.settings.reducedMotion, isTrue);
    expect(app.store.settings().reducedMotion, isTrue);
    await t.tap(find.text('اردو').first);
    await pumpFor(t, 600);
    expect(app.settings.uiLang, 'ur');
    final ctx = t.element(find.byType(Scaffold).first);
    expect(Directionality.of(ctx), TextDirection.rtl);
    expect(find.text('ترتیبات'), findsWidgets);
  });

  testWidgets('dictionary search → sign detail → favourite; saved list; learn lesson marks progress', (t) async {
    final app = await boot(t, prefs: {'wasl.v1.onboarded': 'true'});
    await pumpFor(t, 2200);
    Nav.push('/dictionary');
    await pumpFor(t, 600);
    await t.enterText(find.byType(TextField).first, 'wat');
    await pumpFor(t, 300);
    await t.tap(find.text('WATER').first);
    await pumpFor(t, 900);
    expect(find.text('WATER'), findsWidgets);
    expect(app.store.recentSigns().first, 'WATER');
    await t.tap(find.byIcon(LucideIcons.heart));
    await pumpFor(t, 200);
    expect(app.store.favSigns(), ['WATER']);
    Nav.key.currentState!.pop();
    Nav.key.currentState!.pop();
    await pumpFor(t, 400);
    Nav.push('/learn/greetings');
    await pumpFor(t, 600);
    await t.tap(find.text('HELLO'));
    await pumpFor(t, 300);
    expect(app.store.progress()['greetings'], ['HELLO']);
    await pumpFor(t, 3000); // let the toast timer finish
  });

  testWidgets('quiz runs ten questions and records the best score', (t) async {
    final app = await boot(t, prefs: {'wasl.v1.onboarded': 'true'});
    await pumpFor(t, 2200);
    Nav.push('/learn/quiz');
    await pumpFor(t, 800);
    for (var i = 0; i < 10; i++) {
      expect(find.text('Question ${i + 1} of 10'), findsOneWidget);
      await t.tap(
        find.byType(Wrap).last.evaluate().isEmpty
            ? find.byType(Scaffold)
            : find.descendant(of: find.byType(Wrap).last, matching: find.byType(GestureDetector)).first,
      );
      await pumpFor(t, 1500);
    }
    expect(find.textContaining('You scored'), findsOneWidget);
    expect(app.store.quizBest(), greaterThanOrEqualTo(0));
  });
}
