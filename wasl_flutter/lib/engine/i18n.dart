// Interface language (English / Urdu). Only changes the app's UI text and
// direction, never the sign language AARIZ uses.
import 'strings.dart';

class I18n {
  static String _current = 'en';
  static String get lang => _current;
  static bool get isRTL => _current == 'ur';
  static const langs = ['en', 'ur'];

  static void setLang(String lang) => _current = kStrings.containsKey(lang) ? lang : 'en';

  /// Translate a key; falls back to English, then to the key itself.
  static String t(String key, [Map<String, String>? params]) {
    var s = kStrings[_current]![key] ?? kStrings['en']![key] ?? key;
    params?.forEach((k, v) => s = s.replaceAll('{$k}', v));
    return s;
  }
}
