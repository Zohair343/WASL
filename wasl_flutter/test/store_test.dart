import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wasl/engine/store.dart';

void main() {
  late Store s;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    s = Store.instance;
    await s.hydrate();
    s.resetAll();
  });

  test('settings defaults and patching persist', () {
    expect(s.settings().uiLang, 'en');
    expect(s.settings().avatar['skin'], '#c98e6b');
    s.updateSettings({
      'uiLang': 'ur',
      'avatar': {'skin': '#111111'},
    });
    expect(s.settings().uiLang, 'ur');
    expect(s.settings().avatar['skin'], '#111111');
    expect(s.settings().avatar['shirt'], '#0E5A45'); // merged with defaults
  });

  test('history: dedupes by text+language, caps at 200, removes, clears', () {
    for (var i = 0; i < 205; i++) {
      s.addHistory({'text': 't$i', 'signLanguage': 'ase'});
    }
    expect(s.history().length, 200);
    s.addHistory({'text': 't204', 'signLanguage': 'ase'});
    expect(s.history().where((h) => h['text'] == 't204').length, 1);
    final id = s.history().first['id'] as String;
    s.removeHistory(id);
    expect(s.history().any((h) => h['id'] == id), isFalse);
    s.clearHistory();
    expect(s.history(), isEmpty);
  });

  test('saved, favourites, recents, progress, quiz best', () {
    expect(s.save({'text': 'hi', 'signLanguage': 'ase'}), isNotNull);
    expect(s.save({'text': 'hi', 'signLanguage': 'ase'}), isNull);
    expect(s.isSaved('hi', 'ase'), isTrue);
    s.unsaveText('hi', 'ase');
    expect(s.saved(), isEmpty);
    expect(s.toggleFavSign('HELLO'), isTrue);
    expect(s.toggleFavSign('HELLO'), isFalse);
    for (var i = 0; i < 30; i++) {
      s.addRecentSign('S$i');
    }
    expect(s.recentSigns().length, 24);
    s.markLearned('alphabet', 'FS-A');
    s.markLearned('alphabet', 'FS-A');
    expect(s.progress()['alphabet'], ['FS-A']);
    s.setQuizBest(4);
    s.setQuizBest(2);
    expect(s.quizBest(), 4);
  });

  test('legacy React Native values are imported without overwriting existing data', () {
    s.updateSettings({'uiLang': 'ur'});
    s.importLegacy({
      'wasl.v1.settings': '{"uiLang":"en"}', // existing Flutter value wins
      'wasl.v1.history': '[{"id":"a","at":1,"text":"hello","signLanguage":"ase"}]',
      'other.key': 'ignored',
    });
    expect(s.settings().uiLang, 'ur');
    expect(s.history().single['text'], 'hello');
  });

  test('corrupt stored values reset safely', () {
    s.importLegacy({'wasl.v1.progress': '{not json'});
    expect(s.progress(), isEmpty);
  });
}
