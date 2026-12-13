// DEMONSTRATION translation engine (fully on-device). NOT a sign-language
// translator: a transparent rule-based English -> ASL *gloss approximation*
// so the avatar pipeline can be exercised without a real service.
import '../avatar/timeline.dart';
import '../signs/sign_library.dart';
import 'engine.dart';

const _contractions = <String, List<String>>{
  "i'm": ['i', 'am'],
  "you're": ['you', 'are'],
  "we're": ['we', 'are'],
  "they're": ['they', 'are'],
  "it's": ['it', 'is'],
  "that's": ['that', 'is'],
  "what's": ['what', 'is'],
  "where's": ['where', 'is'],
  "how's": ['how', 'is'],
  "who's": ['who', 'is'],
  "let's": ['let', 'us'],
  "can't": ['can', 'not'],
  "won't": ['will', 'not'],
  'cannot': ['can', 'not'],
  "i've": ['i', 'have'],
  "i'll": ['i', 'will'],
  "i'd": ['i', 'would'],
};

const _omit = {'a', 'an', 'the', 'is', 'am', 'are', 'was', 'were', 'be', 'been', 'being', 'to', 'do', 'does', 'did', 'of', 'and', 'so', 'very', 'just'};
const _wh = {'WHAT', 'WHERE', 'HOW', 'WHO', 'WHY', 'WHEN', 'WHICH'};
const _whWords = {'what', 'where', 'how', 'who', 'why', 'when', 'which'};
const _time = {'NOW', 'TOMORROW', 'YESTERDAY', 'MORNING', 'NIGHT'};

class DemoEngine {
  DemoEngine(this.library);
  final SignLibrary library;
  final String id = 'demo';
  final String label = 'On-device demo (rule-based gloss)';
  final bool isDemo = true;

  bool supports(String signLanguage, String? inputLanguage) => signLanguage == 'ase' && (inputLanguage ?? 'en').startsWith('en');

  Future<TranslationResult> translate({required String text, String inputLanguage = 'en', String signLanguage = 'ase', CancelSignal? signal}) async {
    if (signal?.aborted ?? false) throw TranslationError('aborted', 'Translation cancelled.');
    final src = validateInput(text);
    final tokens = <Token>[];
    final nmm = <Nmm>[];
    final omitted = <String>{};
    final spelled = <String>{};
    final reordered = <String>[];

    final sentences = RegExp(r'[^.!?]+[.!?]*').allMatches(src).map((m) => m.group(0)!).toList();
    for (final sentence in (sentences.isEmpty ? [src] : sentences)) {
      final isQuestion = RegExp(r'\?\s*$').hasMatch(sentence);
      var words = RegExp("[A-Za-zÀ-ɏ؀-ۿ0-9']+").allMatches(sentence.toLowerCase().replaceAll('’', "'").replaceAll('`', "'")).map((m) => m.group(0)!).toList();
      words = words
          .expand<String>((w) {
            if (_contractions.containsKey(w)) return _contractions[w]!;
            if (RegExp(r"n't$").hasMatch(w)) return [w.substring(0, w.length - 3), 'not'];
            return [w.replaceAll(RegExp(r"'(s|re|ve|ll|d|m)$"), '')];
          })
          .where((w) => w.isNotEmpty)
          .toList();
      final sTokens = <Token>[];
      var i = 0;
      while (i < words.length) {
        ({SignDef def, int n, String phrase})? matched;
        for (var n = (words.length - i) < 4 ? words.length - i : 4; n >= 1; n--) {
          final phrase = words.sublist(i, i + n).join(' ');
          final def = library.lookupWord(phrase);
          if (def != null) {
            matched = (def: def, n: n, phrase: phrase);
            break;
          }
        }
        if (matched != null) {
          sTokens.add(Token(gloss: matched.def['id'] as String, type: 'sign', source: matched.phrase));
          i += matched.n;
          continue;
        }
        final w = words[i];
        i++;
        if (_omit.contains(w)) {
          omitted.add(w);
          continue;
        }
        if (RegExp(r'^\d+$').hasMatch(w)) {
          sTokens.add(Token(gloss: w, type: 'number', text: w, source: w));
          continue;
        }
        final lemma = _lemma(w);
        if (lemma != null) {
          sTokens.add(Token(gloss: lemma['id'] as String, type: 'sign', source: w));
          continue;
        }
        final letters = w.replaceAll(RegExp(r'[^a-zA-Z]'), '');
        if (letters.isNotEmpty) {
          sTokens.add(Token(gloss: letters.toUpperCase(), type: 'fingerspell', text: letters, source: w));
          spelled.add(w);
        }
      }

      // Heuristic 1: time expressions move to the front of the clause.
      final timeIdx = sTokens.indexWhere((t) => t.type == 'sign' && _time.contains(t.gloss));
      if (timeIdx > 0) {
        final t = sTokens.removeAt(timeIdx);
        sTokens.insert(0, t);
        reordered.add('${t.gloss} moved to the start (time first)');
      }

      // Heuristic 2: WH-word moves to the end of a WH-question.
      final hasWhWord = words.any(_whWords.contains);
      final isWh = isQuestion && hasWhWord;
      if (isWh) {
        final whIdx = sTokens.indexWhere((t) => _wh.contains(t.gloss));
        if (whIdx >= 0 && whIdx < sTokens.length - 1) {
          final t = sTokens.removeAt(whIdx);
          sTokens.add(t);
          reordered.add('${t.gloss} moved to the end (WH-question)');
        }
      }
      final isYn = isQuestion && !isWh;

      final base = tokens.length;
      tokens.addAll(sTokens);
      if (sTokens.isNotEmpty) {
        if (isWh) {
          nmm.add(Nmm('wh-question', base, tokens.length - 1));
        } else if (isYn) {
          nmm.add(Nmm('yn-question', base, tokens.length - 1));
        }
        final negIdx = sTokens.indexWhere((t) => t.gloss == 'NOT' || t.gloss == 'NO');
        if (negIdx >= 0) nmm.add(Nmm('negation', base + negIdx, tokens.length - 1));
      }
    }

    final notes = <String>['Demonstration mode: rule-based word-by-word approximation, not a grammatical ASL translation. Animations are unverified.'];
    if (omitted.isNotEmpty) notes.add('Not signed (usually omitted in ASL glossing): ${omitted.join(', ')}.');
    if (spelled.isNotEmpty) notes.add('Not in the demo vocabulary, so fingerspelled: ${spelled.join(', ')}.');
    for (final r in reordered) {
      notes.add('Word order: $r.');
    }
    return TranslationResult(
      engineId: id,
      engineLabel: label,
      isDemo: true,
      sourceText: src,
      inputLanguage: inputLanguage,
      signLanguage: signLanguage,
      tokens: tokens,
      nmm: nmm,
      notes: notes,
    );
  }

  SignDef? _lemma(String w) {
    final tries = <String>[];
    if (w.endsWith('ies')) tries.add('${w.substring(0, w.length - 3)}y');
    if (w.endsWith('es')) tries.add(w.substring(0, w.length - 2));
    if (w.endsWith('s')) tries.add(w.substring(0, w.length - 1));
    if (w.endsWith('ing')) tries.addAll([w.substring(0, w.length - 3), '${w.substring(0, w.length - 3)}e']);
    if (w.endsWith('ed')) tries.addAll([w.substring(0, w.length - 2), w.substring(0, w.length - 1)]);
    for (final t in tries) {
      final d = library.lookupWord(t);
      if (d != null) return d;
    }
    return null;
  }
}
