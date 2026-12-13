// Behaviour of the LLM trigger logic and client: no stale/duplicate results, fallback never shown, abort works.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wasl/engine/recognition/sentence_client.dart';
import 'package:wasl/engine/recognition/sentence_session.dart';
import 'package:wasl/engine/recognition/sign_segmenter.dart';

SegmentOutcome _sign(String g, [double c = 0.6]) =>
    SegmentOutcome.sign([GlossScore(g, c), const GlossScore('you', 0.2), const GlossScore('yes', 0.1)], 20);

void main() {
  test('builds after 3 s pause, replaces text, consumes only the built slots', () async {
    final sent = <String>[];
    final calls = <List<List<GlossScore>>>[];
    final gate = Completer<SentenceResult?>();
    final s = SentenceSession(
      build: (slots, abort) {
        calls.add(slots);
        return calls.length == 1 ? gate.future : Future.value(SentenceResult(sentence: 'second.', fallback: false));
      },
      onSentence: sent.add,
    );
    s.onFrame(outcome: _sign('I'), signing: false, clock: 1.0);
    s.onFrame(signing: false, clock: 3.9); // < 3 s
    expect(calls, isEmpty);
    s.onFrame(signing: false, clock: 4.0); // 3 s after the sign -> build
    expect(calls.length, 1);
    s.onFrame(outcome: _sign('hungry'), signing: false, clock: 4.2); // made while the LLM is answering
    s.onFrame(signing: false, clock: 8.0); // busy: no second request, no duplicate
    expect(calls.length, 1);
    gate.complete(SentenceResult(sentence: 'I am here.', fallback: false));
    await Future<void>.delayed(Duration.zero);
    expect(sent, ['I am here.']);
    expect(s.slots.map((e) => e.first.gloss), ['hungry']); // newer sign kept
    await s.finish(); // end-of-capture flush builds what is left
    expect(calls.length, 2);
    expect(calls[1].single.first.gloss, 'hungry');
    expect(sent, ['I am here.', 'second.']);
  });

  test('low-confidence sign ignored, queue keeps newest 8', () async {
    final s = SentenceSession(build: (_, _) async => null, onSentence: (_) {});
    s.onFrame(outcome: _sign('I', 0.19), signing: false, clock: 1);
    expect(s.slots, isEmpty);
    for (var i = 0; i < 11; i++) {
      s.onFrame(outcome: _sign('g$i'), signing: true, clock: 1.0 + i);
    }
    expect(s.slots.length, 8);
    expect(s.slots.first.first.gloss, 'g3');
  });

  test('never builds while a sign is in progress', () async {
    var n = 0;
    final s = SentenceSession(build: (_, _) async { n++; return null; }, onSentence: (_) {});
    s.onFrame(outcome: _sign('I'), signing: false, clock: 1);
    s.onFrame(signing: true, clock: 9);
    expect(n, 0);
    s.onFrame(signing: false, clock: 9.1);
    expect(n, 1);
  });

  test('cancel(): late answer is discarded, request aborted, nothing more starts', () async {
    final sent = <String>[];
    final gate = Completer<SentenceResult?>();
    var aborted = false;
    final s = SentenceSession(
      build: (slots, abort) {
        abort.then((_) => aborted = true);
        return gate.future;
      },
      onSentence: sent.add,
    );
    s.onFrame(outcome: _sign('I'), signing: false, clock: 1);
    s.onFrame(signing: false, clock: 5);
    s.cancel();
    await Future<void>.delayed(Duration.zero);
    expect(aborted, isTrue);
    gate.complete(SentenceResult(sentence: 'stale', fallback: false));
    await Future<void>.delayed(Duration.zero);
    expect(sent, isEmpty);
    s.onFrame(outcome: _sign('you'), signing: false, clock: 20);
    expect(s.slots, isEmpty);
  });

  test('fallback / empty / failed answers are never shown', () async {
    for (final r in <SentenceResult?>[SentenceResult(sentence: 'I hungry.', fallback: true), SentenceResult(sentence: '  ', fallback: false), null]) {
      final sent = <String>[];
      final errs = <Object>[];
      final s = SentenceSession(build: (_, _) async => r, onSentence: sent.add, onFailure: errs.add);
      s.onFrame(outcome: _sign('I'), signing: false, clock: 1);
      await s.finish();
      expect(sent, isEmpty);
      expect(errs, isNotEmpty);
    }
  });

  group('SentenceClient', () {
    late HttpServer server;
    late String base;
    Map<String, dynamic>? lastBody;
    Map<String, String> lastHeaders = {};
    int status = 200;
    Object? reply;
    Duration delay = Duration.zero;

    setUp(() async {
      status = 200;
      reply = {'sentence': 'I am hungry.', 'chosen': ['I', 'hungry'], 'switched': [], 'source': 'gemini:x', 'fallback': false};
      delay = Duration.zero;
      server = await HttpServer.bind('127.0.0.1', 0);
      base = 'http://127.0.0.1:${server.port}';
      server.listen((req) async {
        lastBody = jsonDecode(await utf8.decoder.bind(req).join()) as Map<String, dynamic>;
        lastHeaders = {for (final k in ['x-wasl-token']) k: req.headers.value(k) ?? ''};
        await Future<void>.delayed(delay);
        req.response.statusCode = status;
        req.response.headers.contentType = ContentType.json;
        req.response.write(reply is String ? reply : jsonEncode(reply));
        await req.response.close();
      });
    });
    tearDown(() => server.close(force: true));

    final slots = [
      [const GlossScore('I', 0.71), const GlossScore('you', 0.15), const GlossScore('like', 0.05)],
    ];

    test('request shape + parse', () async {
      final c = SentenceClient(endpoint: '$base/', token: 'tok');
      final r = await c.build(slots, Completer<void>().future);
      expect(r!.sentence, 'I am hungry.');
      expect(r.fallback, isFalse);
      expect(lastBody, {
        'slots': [
          [
            {'gloss': 'I', 'confidence': 0.71},
            {'gloss': 'you', 'confidence': 0.15},
            {'gloss': 'like', 'confidence': 0.05},
          ],
        ],
      });
      expect(lastHeaders['x-wasl-token'], 'tok');
    });

    test('server fallback flag, HTTP errors and garbage -> not a translation', () async {
      final c = SentenceClient(endpoint: base);
      reply = {'sentence': 'I.', 'fallback': true};
      expect((await c.build(slots, Completer<void>().future))!.fallback, isTrue);
      reply = {'sentence': 'I.'}; // missing flag is treated as fallback
      expect((await c.build(slots, Completer<void>().future))!.fallback, isTrue);
      status = 500;
      expect(await c.build(slots, Completer<void>().future), isNull);
      status = 200;
      reply = 'not json';
      expect(await c.build(slots, Completer<void>().future), isNull);
    });

    test('abort and timeout return null', () async {
      delay = const Duration(seconds: 2);
      final abort = Completer<void>();
      final f = SentenceClient(endpoint: base).build(slots, abort.future);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      abort.complete();
      expect(await f, isNull);
      expect(await SentenceClient(endpoint: base, timeout: const Duration(milliseconds: 200)).build(slots, Completer<void>().future), isNull);
    });

    test('language: English requests carry no lang field (older servers unaffected)', () async {
      final c = SentenceClient(endpoint: base);
      await c.build(slots, Completer<void>().future);
      expect(lastBody!.containsKey('lang'), isFalse);
    });

    test('language: Urdu is requested with lang=ur and the Urdu text is used', () async {
      reply = {
        'sentence': 'I am hungry.',
        'fallback': false,
        'translation': {'lang': 'ur', 'text': 'میں بھوکا ہوں۔'},
      };
      final c = SentenceClient(endpoint: base)..language = 'ur';
      final r = await c.build(slots, Completer<void>().future);
      expect(lastBody!['lang'], 'ur');
      expect(r!.sentence, 'میں بھوکا ہوں۔');
      expect(r.fallback, isFalse);
    });

    test('language: Urdu requested but no translation returned -> the English sentence is used', () async {
      reply = {'sentence': 'I am hungry.', 'fallback': false, 'translation': null};
      final c = SentenceClient(endpoint: base)..language = 'ur';
      expect((await c.build(slots, Completer<void>().future))!.sentence, 'I am hungry.');
      reply = {'sentence': 'I am hungry.', 'fallback': false, 'translation': {'lang': 'ur', 'text': '  '}};
      expect((await c.build(slots, Completer<void>().future))!.sentence, 'I am hungry.');
    });

    test('language: English requested ignores any translation field', () async {
      reply = {'sentence': 'I am hungry.', 'fallback': false, 'translation': {'lang': 'ur', 'text': 'میں بھوکا ہوں۔'}};
      final c = SentenceClient(endpoint: base); // language 'en'
      expect((await c.build(slots, Completer<void>().future))!.sentence, 'I am hungry.');
    });

    test('endpoint validation (https only; http for local dev hosts)', () {
      expect(isValidLlmEndpoint('https://a.example'), isTrue);
      expect(isValidLlmEndpoint('http://127.0.0.1:8000'), isTrue);
      expect(isValidLlmEndpoint('http://10.0.2.2:8000'), isTrue);
      expect(isValidLlmEndpoint('http://a.example'), isFalse);
      expect(isValidLlmEndpoint(''), isFalse);
      expect(SentenceClient(endpoint: '').configured, isFalse);
    });
  });
}
