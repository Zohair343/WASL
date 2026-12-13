// Port of test/translation.test.mjs, test/library.test.mjs and test/remote.test.mjs.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:wasl/engine/avatar/timeline.dart';
import 'package:wasl/engine/signs/fingerspelling.dart';
import 'package:wasl/engine/signs/sign_library.dart';
import 'package:wasl/engine/translation/demo_engine.dart';
import 'package:wasl/engine/translation/engine.dart';
import 'package:wasl/engine/translation/remote_engine.dart';
import 'package:wasl/engine/translation/service.dart';

import 'helpers.dart';

String gl(TranslationResult r) => r.tokens.map((t) => t.type == 'fingerspell' ? 'fs-${t.gloss}' : t.gloss).join(' ');

void main() {
  final lib = makeLibrary();
  final demo = DemoEngine(lib);

  group('demo engine', () {
    test('maps known words and multi-word phrases to signs', () async {
      expect(gl(await demo.translate(text: 'Thank you')), 'THANK-YOU');
      expect(gl(await demo.translate(text: 'I love you')), 'I-LOVE-YOU');
      expect(gl(await demo.translate(text: 'I need help')), 'ME NEED HELP');
    });

    test('WH-question: wh-sign moves to the end and gets wh NMM over the clause', () async {
      final r = await demo.translate(text: 'What is your name?');
      expect(gl(r), 'YOUR NAME WHAT');
      expect(r.nmm, [const Nmm('wh-question', 0, 2)]);
      expect(r.notes.any((n) => n.contains('WH-question')), isTrue);
    });

    test('yes/no question gets yn NMM; negation gets a negation marker', () async {
      final r = await demo.translate(text: 'Are you deaf?');
      expect(gl(r), 'YOU DEAF');
      expect(r.nmm[0].type, 'yn-question');
      final n = await demo.translate(text: "I don't understand.");
      expect(gl(n), 'ME NOT UNDERSTAND');
      expect(n.nmm, [const Nmm('negation', 1, 2)]);
    });

    test('time expressions move to the front', () async {
      expect(gl(await demo.translate(text: 'I go home tomorrow')), 'TOMORROW ME GO HOME');
    });

    test('unknown words are fingerspelled and reported; numbers become number tokens', () async {
      final r = await demo.translate(text: 'My name is Ana and I am 7');
      expect(gl(r), 'MY NAME fs-ANA ME 7');
      expect(r.tokens[4].type, 'number');
      expect(r.notes.any((n) => RegExp(r'fingerspelled: ana').hasMatch(n)), isTrue);
      expect(r.notes.any((n) => n.contains('omitted') && n.contains('is')), isTrue);
    });

    test('simple lemmatisation finds inflected forms', () async {
      expect(gl(await demo.translate(text: 'helping')), 'HELP');
    });

    test('results are always labelled as demo', () async {
      final r = await demo.translate(text: 'hello');
      expect(r.isDemo, isTrue);
      expect(r.notes[0], contains('not a grammatical ASL translation'));
    });

    test('input validation', () {
      expect(() => validateInput('   '), throwsA(isA<TranslationError>().having((e) => e.code, 'code', 'input')));
      expect(() => validateInput('!!!'), throwsA(isA<TranslationError>()));
      expect(() => validateInput('a' * 501), throwsA(isA<TranslationError>()));
      expect(validateInput('  hi   there '), 'hi there');
    });
  });

  group('service', () {
    test('resolves tokens to animation items and reports missing', () async {
      final svc = TranslationService(library: lib);
      final r = await svc.translate(text: 'Hello Bob', inputLanguage: 'en', signLanguage: 'ase');
      expect(r.items.map((i) => i.kind), ['sign', 'letter', 'letter', 'letter']);
      expect(r.missing, isEmpty);
    });

    test('never silently falls back from remote to demo', () async {
      final svc = TranslationService(library: lib);
      expect(
        () => svc.translate(text: 'hi', inputLanguage: 'en', signLanguage: 'ase', mode: 'remote'),
        throwsA(isA<TranslationError>().having((e) => e.code, 'code', 'unavailable')),
      );
    });

    test('demo refuses unsupported language pairs', () async {
      final svc = TranslationService(library: lib);
      expect(
        () => svc.translate(text: 'hi', inputLanguage: 'en', signLanguage: 'bfi'),
        throwsA(isA<TranslationError>().having((e) => e.code, 'code', 'unsupported')),
      );
    });

    test('registers validated animation data and reports missing signs', () async {
      final svc = TranslationService(library: makeLibrary(), endpoint: 'https://x.test');
      svc.remote = RemoteEngine(
        endpoint: 'https://x.test',
        client: MockClient(
          (req) async => http.Response(
            jsonEncode({
              'tokens': [
                {'gloss': 'HELLO', 'type': 'sign'},
                {'gloss': 'BANANA', 'type': 'sign'},
                {'gloss': 'WAVE-2', 'type': 'sign'},
              ],
              'animations': {
                'WAVE-2': {
                  'gloss': 'WAVE-2',
                  'keys': [
                    {
                      'R': {'hs': '5', 'loc': 'neutralHigh'},
                    },
                  ],
                },
                'BAD': {
                  'keys': [
                    {
                      'R': {'hs': 'nope'},
                    },
                  ],
                },
              },
            }),
            200,
          ),
        ),
      );
      final r = await svc.translate(text: 'x', inputLanguage: 'en', signLanguage: 'ase', mode: 'remote');
      expect(r.items.map((i) => i.kind), ['sign', 'missing', 'sign']);
      expect(r.missing, ['BANANA']);
      expect(r.notes.any((n) => n.contains('failed validation')), isTrue);
      expect(r.notes.any((n) => n.contains('No animation available for: BANANA')), isTrue);
    });
  });

  group('sign library', () {
    test('every sign in the demo pack is valid', () {
      final pack = readPack();
      final errors = (pack['signs'] as List).expand(validateSign).toList();
      expect(errors, isEmpty);
      expect((pack['signs'] as List).length, greaterThanOrEqualTo(50));
      expect(pack['verification'], contains('UNVERIFIED'));
    });

    test('ids are unique and related signs exist', () {
      final signs = (readPack()['signs'] as List).cast<Map>();
      final ids = signs.map((s) => s['id']).toSet();
      expect(ids.length, signs.length);
      for (final s in signs) {
        for (final r in (s['related'] as List?) ?? const []) {
          expect(ids.contains(r), isTrue, reason: '${s['id']} -> $r');
        }
      }
    });

    test('all letters and numbers have valid definitions', () {
      expect(alphabet.length, 26);
      for (final c in alphabet) {
        expect(validateSign(letterDef(c)), isEmpty, reason: c);
      }
      for (final n in numbers) {
        expect(validateSign(numberDef(n)), isEmpty, reason: '$n');
      }
    });

    test('validator rejects bad data', () {
      expect(
        validateSign({
          'id': 'X',
          'keys': [
            {
              'R': {'hs': 'nope'},
            },
          ],
        }),
        isNotEmpty,
      );
      expect(
        validateSign({
          'id': 'X',
          'keys': [
            {
              'R': {'loc': 'nowhere'},
            },
          ],
        }),
        isNotEmpty,
      );
      expect(
        validateSign({
          'id': 'X',
          'keys': [
            {
              'R': {'palm': 'sideways'},
            },
          ],
        }),
        isNotEmpty,
      );
      expect(
        validateSign({
          'id': 'X',
          'keys': [
            {
              'L': {
                'loc': {'hand': 'dom', 'at': 'palm'},
              },
            },
          ],
        }),
        isNotEmpty,
      );
      expect(validateSign({'id': 'X', 'keys': []}), isNotEmpty);
    });

    test('lookup, search, missing handling, double letters', () {
      final l = makeLibrary();
      expect(l.lookupWord('Thanks')!['id'], 'THANK-YOU');
      expect(l.search('wat').first['id'], 'WATER');
      final r = l.resolveTokens([Token(gloss: 'HELLO', type: 'sign'), Token(gloss: 'NOPE', type: 'sign'), Token(gloss: 'ANNA', type: 'fingerspell')]);
      expect(r.items.map((i) => i.kind), ['sign', 'missing', 'letter', 'letter', 'letter', 'letter']);
      expect(r.missing, ['NOPE']);
      final off3 = ((r.items[3].def!['keys'] as List)[0]['R'] as Map)['off'];
      final off4 = ((r.items[4].def!['keys'] as List)[0]['R'] as Map)['off'];
      expect(off3, isNot(off4));
    });

    test('release and reload a pack', () {
      final l = makeLibrary();
      l.releasePack('ase-demo');
      expect(l.get('HELLO'), isNull);
      l.loadPack(readPack());
      expect(l.get('HELLO'), isNotNull);
    });
  });

  group('remote engine', () {
    test('endpoint validation: https only (http for local dev hosts)', () {
      expect(isValidEndpoint('https://api.example.org'), isTrue);
      expect(isValidEndpoint('http://api.example.org'), isFalse);
      expect(isValidEndpoint('http://10.0.2.2:8080'), isTrue);
      expect(isValidEndpoint('javascript:alert(1)'), isFalse);
      expect(isValidEndpoint(''), isFalse);
    });

    test('successful translation follows the documented contract', () async {
      final calls = <(String, Map)>[];
      final e = RemoteEngine(
        endpoint: 'https://x.test/',
        client: MockClient((req) async {
          calls.add((req.url.toString(), jsonDecode(req.body) as Map));
          expect(req.headers['X-Wasl-Client'] ?? req.headers['x-wasl-client'], '1.0.0');
          return http.Response(
            jsonEncode({
              'tokens': [
                {'gloss': 'HELLO', 'type': 'sign'},
              ],
              'nmm': [],
              'engine': {'name': 'TestMT', 'version': '2'},
            }),
            200,
          );
        }),
      );
      final r = await e.translate(text: 'hello', inputLanguage: 'en', signLanguage: 'ase');
      expect(calls[0].$1, 'https://x.test/v1/translate');
      expect(calls[0].$2, {'text': 'hello', 'inputLanguage': 'en', 'signLanguage': 'ase'});
      expect(r.isDemo, isFalse);
      expect(r.engineLabel, 'TestMT 2');
    });

    test('retries once on 5xx then succeeds', () async {
      var n = 0;
      final e = RemoteEngine(
        endpoint: 'https://x.test',
        client: MockClient((_) async => ++n == 1 ? http.Response('{}', 503) : http.Response(jsonEncode({'tokens': []}), 200)),
      );
      final r = await e.translate(text: 'hi');
      expect(n, 2);
      expect(r.tokens, isEmpty);
    });

    test('timeout surfaces as a retryable timeout error', () async {
      final e = RemoteEngine(
        endpoint: 'https://x.test',
        timeoutMs: 50,
        retries: 0,
        client: MockClient((_) => Future.delayed(const Duration(seconds: 2), () => http.Response('{}', 200))),
      );
      await expectLater(
        e.translate(text: 'hi'),
        throwsA(isA<TranslationError>().having((x) => x.code, 'code', 'timeout').having((x) => x.retryable, 'retryable', true)),
      );
    });

    test('network failure and malformed responses are reported, not hidden', () async {
      final down = RemoteEngine(endpoint: 'https://x.test', retries: 0, client: MockClient((_) async => throw http.ClientException('Failed to fetch')));
      await expectLater(down.translate(text: 'hi'), throwsA(isA<TranslationError>().having((x) => x.code, 'code', 'network')));
      final bad = RemoteEngine(
        endpoint: 'https://x.test',
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'tokens': [
                {'gloss': 'X', 'type': 'dance'},
              ],
            }),
            200,
          ),
        ),
      );
      await expectLater(bad.translate(text: 'hi'), throwsA(isA<TranslationError>().having((x) => x.code, 'code', 'bad-response')));
    });

    test('abort signal cancels an in-flight request', () async {
      final sig = CancelSignal();
      final e = RemoteEngine(
        endpoint: 'https://x.test',
        retries: 0,
        client: MockClient((_) => Future.delayed(const Duration(seconds: 2), () => http.Response('{}', 200))),
      );
      final f = e.translate(text: 'hi', signal: sig);
      Future.delayed(const Duration(milliseconds: 30), sig.abort);
      await expectLater(f, throwsA(isA<TranslationError>().having((x) => x.code, 'code', 'aborted')));
    });
  });

  test('timeline sanity (pure data)', () {
    final items = ['HELLO', 'MY', 'NAME'].map((id) => PlayItem(kind: 'sign', def: lib.get(id), label: id)).toList()
      ..add(PlayItem(kind: 'missing', label: 'XYZ'));
    final tl = compileTimeline(items, nmm: const [NmmRange('wh-question', 0, 2)]);
    for (final tr in tl.tracks.values) {
      for (var i = 1; i < tr.length; i++) {
        expect(tr[i].t >= tr[i - 1].t, isTrue);
      }
    }
    expect(tl.segments.length, 4);
    expect(tl.segments[3].kind, 'missing');
    expect(identical(tl.tracks['R']!.first.v, restSpec), isTrue);
    expect(identical(tl.tracks['R']!.last.v, restSpec), isTrue);
    expect(tl.overlays.length, 1);
    expect(tl.duration, inInclusiveRange(2, 8));
  });
}
