// Local persistence (no account, nothing leaves the device).
// Values are versioned JSON under the same keys as the React Native app
// ("wasl.v1.*"), held in memory for synchronous access and written through to
// SharedPreferences. hydrate() must run once before the first screen.
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'package:shared_preferences/shared_preferences.dart';

const _prefix = 'wasl.v1.';
const _historyLimit = 200;
const _recentLimit = 24;

typedef Json = Map<String, dynamic>;

class Settings {
  Settings(this.raw);
  final Json raw;

  static final Json defaults = {
    'theme': 'dark',
    'signLanguage': 'ase',
    'inputLanguage': 'en',
    'mode': 'demo',
    'endpoint': '',
    'speed': 1,
    'showGloss': true,
    'captions': true,
    'leftHanded': false,
    'reducedMotion': false,
    'lowPower': false,
    'framing': 'upper',
    'uiLang': 'en',
    'userMode': null,
    'avatar': {'skin': '#c98e6b', 'shirt': '#0E5A45', 'hair': '#1f1612'},
    'speechConsent': false,
  };

  String get signLanguage => raw['signLanguage'] as String? ?? 'ase';
  String get inputLanguage => raw['inputLanguage'] as String? ?? 'en';
  String get mode => raw['mode'] as String? ?? 'demo';
  String get endpoint => raw['endpoint'] as String? ?? '';
  double get speed => ((raw['speed'] ?? 1) as num).toDouble();
  bool get showGloss => raw['showGloss'] != false;
  bool get captions => raw['captions'] != false;
  bool get leftHanded => raw['leftHanded'] == true;
  bool get reducedMotion => raw['reducedMotion'] == true;
  bool get lowPower => raw['lowPower'] == true;
  String get framing => raw['framing'] as String? ?? 'upper';
  String get uiLang => raw['uiLang'] as String? ?? 'en';
  String? get userMode => raw['userMode'] as String?;
  Map<String, String> get avatar => (raw['avatar'] as Map).map((k, v) => MapEntry(k as String, v as String));
}

class Store {
  Store._();
  static final Store instance = Store._();

  final Map<String, String> _memory = {};
  SharedPreferences? _prefs;
  final List<void Function(String)> _listeners = [];

  /// Forget everything held in memory (tests only; hydrate() reloads from SharedPreferences).
  @visibleForTesting
  void debugForgetMemory() {
    _memory.clear();
    _listeners.clear();
  }

  Future<void> hydrate() async {
    try {
      _prefs = await SharedPreferences.getInstance();
      for (final k in _prefs!.getKeys().where((k) => k.startsWith(_prefix))) {
        final v = _prefs!.getString(k);
        if (v != null) _memory[k] = v;
      }
    } catch (_) {
      // first run or storage unavailable: start empty
    }
  }

  /// Seed values imported from a previous React Native install. Existing Flutter values win.
  void importLegacy(Map<String, String> entries) {
    for (final e in entries.entries) {
      if (!e.key.startsWith(_prefix) || _memory.containsKey(e.key)) continue;
      _memory[e.key] = e.value;
      _prefs?.setString(e.key, e.value);
    }
  }

  void Function() onChange(void Function(String) f) {
    _listeners.add(f);
    return () => _listeners.remove(f);
  }

  void _emit(String what) {
    for (final f in List.of(_listeners)) {
      f(what);
    }
  }

  dynamic _read(String key, dynamic fallback) {
    try {
      final raw = _memory[_prefix + key];
      return raw == null ? fallback : jsonDecode(raw);
    } catch (_) {
      return fallback; // corrupt values reset safely
    }
  }

  bool _write(String key, dynamic value) {
    try {
      final s = jsonEncode(value);
      _memory[_prefix + key] = s;
      _prefs?.setString(_prefix + key, s);
      return true;
    } catch (_) {
      return false;
    }
  }

  void _remove(String key) {
    _memory.remove(_prefix + key);
    _prefs?.remove(_prefix + key);
  }

  static String _uid() =>
      DateTime.now().millisecondsSinceEpoch.toRadixString(36) + math.Random().nextInt(1 << 30).toRadixString(36).padLeft(6, '0').substring(0, 6);

  // --- settings
  Settings settings() {
    final s = _read('settings', <String, dynamic>{});
    final saved = s is Map ? Map<String, dynamic>.from(s) : <String, dynamic>{};
    final out = <String, dynamic>{...Settings.defaults, ...saved};
    out['avatar'] = {...(Settings.defaults['avatar'] as Map), ...((saved['avatar'] as Map?) ?? const {})};
    return Settings(out);
  }

  Settings updateSettings(Map<String, dynamic> patch) {
    final s = Settings({...settings().raw, ...patch});
    _write('settings', s.raw);
    _emit('settings');
    return s;
  }

  bool onboarded() => _read('onboarded', false) == true;
  void setOnboarded([bool v = true]) => _write('onboarded', v);

  // --- translation history
  List<Json> history() => (_read('history', const []) as List).map((e) => Json.from(e as Map)).toList();

  Json addHistory(Json entry) {
    final item = <String, dynamic>{'id': _uid(), 'at': DateTime.now().millisecondsSinceEpoch, ...entry};
    final list = [item, ...history().where((h) => !(h['text'] == entry['text'] && h['signLanguage'] == entry['signLanguage']))].take(_historyLimit).toList();
    _write('history', list);
    _emit('history');
    return item;
  }

  void removeHistory(String id) {
    _write('history', history().where((h) => h['id'] != id).toList());
    _emit('history');
  }

  void clearHistory() {
    _write('history', []);
    _emit('history');
  }

  // --- saved translations
  List<Json> saved() => (_read('saved', const []) as List).map((e) => Json.from(e as Map)).toList();
  bool isSaved(String text, String lang) => saved().any((s) => s['text'] == text && s['signLanguage'] == lang);

  Json? save(Json entry) {
    if (isSaved(entry['text'] as String, entry['signLanguage'] as String)) return null;
    final item = <String, dynamic>{'id': _uid(), 'at': DateTime.now().millisecondsSinceEpoch, ...entry};
    _write('saved', [item, ...saved()]);
    _emit('saved');
    return item;
  }

  void unsave(String id) {
    _write('saved', saved().where((s) => s['id'] != id).toList());
    _emit('saved');
  }

  void unsaveText(String text, String lang) {
    _write('saved', saved().where((s) => !(s['text'] == text && s['signLanguage'] == lang)).toList());
    _emit('saved');
  }

  // --- dictionary favourites & recents
  List<String> favSigns() => (_read('favSigns', const []) as List).cast<String>();
  bool toggleFavSign(String id) {
    final f = favSigns();
    final next = f.contains(id) ? f.where((x) => x != id).toList() : [id, ...f];
    _write('favSigns', next);
    _emit('favSigns');
    return next.contains(id);
  }

  List<String> recentSigns() => (_read('recentSigns', const []) as List).cast<String>();
  void addRecentSign(String id) {
    _write('recentSigns', [id, ...recentSigns().where((x) => x != id)].take(_recentLimit).toList());
    _emit('recentSigns');
  }

  void clearRecentSigns() {
    _write('recentSigns', []);
    _emit('recentSigns');
  }

  // --- learning progress
  Map<String, List<String>> progress() {
    final p = _read('progress', const <String, dynamic>{}) as Map;
    return p.map((k, v) => MapEntry(k as String, (v as List).cast<String>()));
  }

  void markLearned(String lessonId, String itemId) {
    final p = progress();
    p[lessonId] = {...(p[lessonId] ?? const <String>[]), itemId}.toList();
    _write('progress', p);
    _emit('progress');
  }

  int quizBest() => ((_read('quizBest', 0)) as num).toInt();
  void setQuizBest(int n) {
    if (n > quizBest()) _write('quizBest', n);
  }

  void resetAll() {
    for (final k in ['settings', 'onboarded', 'history', 'saved', 'favSigns', 'recentSigns', 'progress', 'quizBest']) {
      _remove(k);
    }
    _emit('all');
  }
}
