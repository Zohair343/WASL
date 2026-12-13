// Sign asset manager: loads sign packs (JSON), validates every definition,
// maps glosses and words to animation definitions, registers animation data
// delivered by a remote service, and resolves translation tokens into items.
import '../avatar/handshapes.dart';
import '../avatar/pose_solver.dart';
import '../avatar/timeline.dart';
import '../translation/engine.dart';
import 'fingerspelling.dart';

List<String> validateSign(dynamic def) {
  final errors = <String>[];
  if (def is! Map || def['id'] is! String || (def['id'] as String).isEmpty) return ['missing id'];
  final id = def['id'] as String;
  final keys = def['keys'];
  if (keys is! List || keys.isEmpty) errors.add('$id: no keys');
  final list = keys is List ? keys : const [];
  for (var i = 0; i < list.length; i++) {
    final k = list[i] as Map;
    for (final hand in ['R', 'L']) {
      final s = k[hand];
      if (s == null) continue;
      s as Map;
      final where = '$id key $i $hand';
      if (s['hs'] != null && !hasHandshape(s['hs'] as String)) errors.add('$where: unknown handshape ${s['hs']}');
      final loc = s['loc'];
      if (loc != null) {
        if (loc is String && !locations.containsKey(loc)) errors.add('$where: unknown location $loc');
        if (loc is Map) {
          if (hand == 'L') errors.add('$where: non-dominant hand cannot be placed relative to the dominant hand');
          if (loc['at'] != null && !contacts.contains(loc['at'])) errors.add('$where: unknown contact ${loc['at']}');
        }
      }
      if (s['palm'] != null && !isValidDir(s['palm'])) errors.add('$where: bad palm ${s['palm']}');
      if (s['fing'] != null && !isValidDir(s['fing'])) errors.add('$where: bad fing ${s['fing']}');
      if (s['contact'] != null && !contacts.contains(s['contact'])) errors.add('$where: unknown contact ${s['contact']}');
      final off = s['off'];
      if (off != null && (off is! List || off.length != 3 || off.any((x) => x is! num || x.abs() > 0.5))) errors.add('$where: bad offset');
    }
    final d = k['d'];
    if (i > 0 && d != null && (d is! num || d < 0 || d > 5000)) errors.add('$id key $i: bad duration');
  }
  return errors;
}

String _norm(String w) => w.toLowerCase().replaceAll('’', "'").trim();

class SignPack {
  SignPack(this.meta, this.signs);
  final Map<String, dynamic> meta;
  final List<SignDef> signs;
}

class SignLibrary {
  final Map<String, SignPack> packs = {};
  final Map<String, SignDef> byId = {};
  final Map<String, String> byWord = {};
  final Map<String, SignDef> remote = {};
  final List<String> invalid = [];

  /// Load an already-parsed sign pack.
  Map<String, dynamic> loadPack(Map<String, dynamic> pack) {
    if (pack['format'] != 'wasl-sign-pack') throw StateError('Not a WASL sign pack');
    if (pack['formatVersion'] != 1) throw StateError('Unsupported sign pack version ${pack['formatVersion']}');
    final signs = <SignDef>[];
    for (final raw in (pack['signs'] as List)) {
      final def = Map<String, dynamic>.from(raw as Map);
      final errs = validateSign(def);
      if (errs.isNotEmpty) {
        invalid.addAll(errs);
        continue;
      }
      final d = {...def, 'pack': pack['id'], 'status': def['status'] ?? 'demo-unverified', 'signLanguage': pack['signLanguage']};
      signs.add(d);
      byId[d['id'] as String] = d;
      for (final w in ((d['words'] as List?) ?? const []).cast<String>()) {
        byWord.putIfAbsent(_norm(w), () => d['id'] as String);
      }
    }
    final meta = Map<String, dynamic>.from(pack)..remove('signs');
    packs[pack['id'] as String] = SignPack(meta, signs);
    return {'id': pack['id'], 'count': signs.length, 'invalid': invalid.length};
  }

  void releasePack(String id) {
    final p = packs[id];
    if (p == null) return;
    for (final s in p.signs) {
      byId.remove(s['id']);
      for (final w in ((s['words'] as List?) ?? const []).cast<String>()) {
        if (byWord[_norm(w)] == s['id']) byWord.remove(_norm(w));
      }
    }
    packs.remove(id);
  }

  List<String> registerRemote(Map<String, dynamic> defs) {
    final rejected = <String>[];
    defs.forEach((id, def) {
      if (def is! Map) {
        rejected.add('$id: not an object');
        return;
      }
      final d = <String, dynamic>{...Map<String, dynamic>.from(def), 'id': id, 'status': def['status'] ?? 'service-provided'};
      final errs = validateSign(d);
      if (errs.isNotEmpty) {
        rejected.addAll(errs);
      } else {
        remote[id] = d;
      }
    });
    return rejected;
  }

  SignDef? get(String id) => remote[id] ?? byId[id];

  SignDef? lookupWord(String word) {
    final id = byWord[_norm(word)];
    return id != null ? get(id) : null;
  }

  List<SignDef> all() => byId.values.toList();

  Map<String, String> categories() {
    final out = <String, String>{};
    for (final p in packs.values) {
      out.addAll(((p.meta['categories'] as Map?) ?? const {}).cast<String, String>());
    }
    return out;
  }

  Map<String, dynamic>? meta(String packId) => packs[packId]?.meta;

  List<SignDef> search(String? q, [String? category]) {
    final s = _norm(q ?? '');
    final scored = <(SignDef, int)>[];
    for (final d in all()) {
      if (category != null && category.isNotEmpty && d['category'] != category) continue;
      var score = 0;
      if (s.isEmpty) {
        score = 1;
      } else {
        final g = (d['gloss'] as String).toLowerCase();
        final words = ((d['words'] as List?) ?? const []).cast<String>();
        if (g == s || words.any((w) => _norm(w) == s)) {
          score = 3;
        } else if (g.startsWith(s) || words.any((w) => _norm(w).startsWith(s))) {
          score = 2;
        } else if (g.contains(s) || words.any((w) => _norm(w).contains(s)) || ((d['meaning'] as String?) ?? '').toLowerCase().contains(s)) {
          score = 1;
        }
      }
      if (score > 0) scored.add((d, score));
    }
    scored.sort((a, b) => b.$2 != a.$2 ? b.$2.compareTo(a.$2) : (a.$1['gloss'] as String).compareTo(b.$1['gloss'] as String));
    return scored.map((e) => e.$1).toList();
  }

  /// Turn translation tokens into playable items. Missing signs are reported, never replaced.
  ({List<PlayItem> items, List<String> missing}) resolveTokens(List<Token> tokens) {
    final items = <PlayItem>[];
    final missing = <String>[];
    for (var ti = 0; ti < tokens.length; ti++) {
      final tok = tokens[ti];
      if (tok.type == 'fingerspell') {
        final letters = (tok.text ?? tok.gloss).replaceAll(RegExp(r'[^a-zA-Z]'), '').toUpperCase().split('').where((c) => c.isNotEmpty).toList();
        for (var li = 0; li < letters.length; li++) {
          final def = letterDef(letters[li]);
          if (def != null)
            items.add(
              PlayItem(kind: 'letter', def: _withDoubleLetter(def, li > 0 && letters[li - 1] == letters[li]), label: letters[li], token: ti, group: tok.gloss),
            );
        }
        if (letters.isEmpty) {
          items.add(PlayItem(kind: 'missing', label: tok.gloss, token: ti));
          missing.add(tok.gloss);
        }
        continue;
      }
      if (tok.type == 'number') {
        final raw = tok.text ?? tok.gloss;
        final n = int.tryParse(RegExp(r'^\s*[+-]?\d+').stringMatch(raw)?.trim() ?? '');
        if (n != null && n >= 0 && n <= 10) {
          items.add(PlayItem(kind: 'sign', def: numberDef(n), label: '$n', token: ti));
        } else {
          final digits = raw.replaceAll(RegExp(r'\D'), '').split('').where((c) => c.isNotEmpty).toList();
          for (final dg in digits) {
            items.add(PlayItem(kind: 'letter', def: numberDef(int.parse(dg)), label: dg, token: ti, group: tok.gloss));
          }
          if (digits.isEmpty) {
            items.add(PlayItem(kind: 'missing', label: tok.gloss, token: ti));
            missing.add(tok.gloss);
          }
        }
        continue;
      }
      final def = get(tok.gloss);
      if (def != null) {
        items.add(PlayItem(kind: 'sign', def: def, label: def['gloss'] as String, token: ti));
      } else {
        items.add(PlayItem(kind: 'missing', label: tok.gloss, token: ti));
        missing.add(tok.gloss);
      }
    }
    return (items: items, missing: missing);
  }
}

/// Repeated letters in fingerspelling get a small sideways slide so they read as two letters.
SignDef _withDoubleLetter(SignDef def, bool isDouble) {
  if (!isDouble) return def;
  final keys = (def['keys'] as List).map((k) {
    k as Map<String, dynamic>;
    final r = k['R'] as Map<String, dynamic>?;
    if (r == null) return k;
    final off = ((r['off'] as List?) ?? const [0, 0, 0]).map((e) => (e as num).toDouble()).toList();
    return {
      ...k,
      'R': {
        ...r,
        'off': [off[0] + 0.035, off[1], off[2]],
      },
    };
  }).toList();
  return {...def, 'keys': keys};
}
