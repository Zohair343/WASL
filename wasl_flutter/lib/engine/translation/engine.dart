// Translation engine contract (on-device demo, remote service, future providers).
import '../avatar/timeline.dart';

class TranslationError implements Exception {
  /// code: 'unavailable' | 'network' | 'timeout' | 'bad-response' | 'unsupported' | 'input' | 'server' | 'aborted'
  TranslationError(this.code, this.message, {this.retryable = false, this.cause});
  final String code, message;
  final bool retryable;
  final Object? cause;
  @override
  String toString() => message;
}

/// Minimal AbortSignal equivalent.
class CancelSignal {
  bool _aborted = false;
  final List<void Function()> _cbs = [];
  bool get aborted => _aborted;
  void abort() {
    if (_aborted) return;
    _aborted = true;
    for (final f in List.of(_cbs)) {
      f();
    }
  }

  void Function() onAbort(void Function() f) {
    if (_aborted) {
      f();
      return () {};
    }
    _cbs.add(f);
    return () => _cbs.remove(f);
  }
}

const maxInputChars = 500;

/// Validate user input before it reaches any engine. Returns cleaned text or throws.
String validateInput(String? text) {
  final t = (text ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (t.isEmpty) throw TranslationError('input', 'Type or say something to translate.');
  if (t.length > maxInputChars) throw TranslationError('input', 'Please keep it under $maxInputChars characters (currently ${t.length}).');
  if (!RegExp('[A-Za-zÀ-ɏ؀-ۿ0-9]').hasMatch(t)) throw TranslationError('input', 'The text has no letters or numbers to translate.');
  return t;
}

class Token {
  Token({required this.gloss, required this.type, this.text, this.source});
  final String gloss;
  final String type; // 'sign' | 'fingerspell' | 'number'
  final String? text, source;
}

class Nmm {
  const Nmm(this.type, this.from, this.to);
  final String type;
  final int from, to;
  @override
  bool operator ==(Object o) => o is Nmm && o.type == type && o.from == from && o.to == to;
  @override
  int get hashCode => Object.hash(type, from, to);
}

class TranslationResult {
  TranslationResult({
    required this.engineId,
    required this.engineLabel,
    required this.isDemo,
    required this.sourceText,
    required this.inputLanguage,
    required this.signLanguage,
    required this.tokens,
    required this.nmm,
    required this.notes,
    this.animations,
  });
  final String engineId, engineLabel, sourceText, inputLanguage, signLanguage;
  final bool isDemo;
  final List<Token> tokens;
  final List<Nmm> nmm;
  final Map<String, dynamic>? animations;
  final List<String> notes;
  List<PlayItem> items = [];
  List<String> missing = [];
}

const _tokenTypes = {'sign', 'fingerspell', 'number'};
const _nmmTypes = {'yn-question', 'wh-question', 'negation', 'conditional'};

/// Strictly validate a remote response; returns the decoded object or throws.
Map<String, dynamic> validateResult(dynamic r) {
  if (r is! Map) throw TranslationError('bad-response', 'Empty response from the translation service.');
  final tokens = r['tokens'];
  if (tokens is! List) throw TranslationError('bad-response', 'Translation service response has no tokens.');
  if (tokens.length > 400) throw TranslationError('bad-response', 'Translation service response is too long.');
  for (final t in tokens) {
    if (t is! Map || t['gloss'] is! String || (t['gloss'] as String).isEmpty || (t['gloss'] as String).length > 64 || !_tokenTypes.contains(t['type'])) {
      throw TranslationError('bad-response', 'Translation service returned an invalid token.');
    }
  }
  for (final n in (r['nmm'] as List?) ?? const []) {
    if (n is! Map || !_nmmTypes.contains(n['type']) || n['from'] is! int || n['to'] is! int || (n['from'] as int) > (n['to'] as int)) {
      throw TranslationError('bad-response', 'Translation service returned an invalid non-manual marker.');
    }
  }
  return Map<String, dynamic>.from(r);
}
