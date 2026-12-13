// Remote translation engine: talks to a WASL-compatible translation backend
// over HTTPS. The endpoint is whatever the operator configures and must
// implement the contract in docs/TRANSLATION_API.md. API keys never live in the
// app. Same endpoints, headers, retry and error mapping as the original.
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'engine.dart';

bool isValidEndpoint(String url) {
  final u = Uri.tryParse(url);
  if (u == null || !u.hasScheme || u.host.isEmpty) return false;
  // HTTPS only; plain HTTP is allowed for local development hosts.
  return u.scheme == 'https' || (u.scheme == 'http' && const ['localhost', '127.0.0.1', '10.0.2.2'].contains(u.host));
}

class RemoteStatus {
  RemoteStatus({required this.available, this.reason, this.message, this.signLanguages = const [], this.name});
  final bool available;
  final String? reason, message, name;
  final List<Map<String, dynamic>> signLanguages;
}

class RemoteEngine {
  RemoteEngine({required String endpoint, this.timeoutMs = 15000, this.retries = 1, http.Client? client, this.clientVersion = '1.0.0'})
    : endpoint = endpoint.replaceAll(RegExp(r'/+$'), ''),
      _client = client ?? http.Client();
  final String endpoint;
  final int timeoutMs, retries;
  final String clientVersion;
  final http.Client _client;
  final String id = 'remote';
  final String label = 'Translation service';
  final bool isDemo = false;
  Map<String, dynamic>? _caps;

  bool get configured => isValidEndpoint(endpoint);

  Future<dynamic> _request(String path, {String method = 'GET', Object? body, CancelSignal? signal}) async {
    if (!configured) throw TranslationError('unavailable', 'No translation service is configured.');
    var attempt = 0;
    for (;;) {
      void Function() offAbort = () {};
      final aborted = Completer<void>();
      if (signal != null) offAbort = signal.onAbort(() => aborted.isCompleted ? null : aborted.complete());
      try {
        final req = http.Request(method, Uri.parse(endpoint + path))
          ..headers.addAll({'Content-Type': 'application/json', 'Accept': 'application/json', 'X-Wasl-Client': clientVersion});
        if (body != null) req.body = jsonEncode(body);
        final res = await Future.any<http.Response>([
          _client.send(req).then(http.Response.fromStream),
          aborted.future.then((_) => throw TranslationError('aborted', 'Translation cancelled.')),
        ]).timeout(Duration(milliseconds: timeoutMs));
        if (res.statusCode >= 500) throw TranslationError('server', 'The translation service had a problem (HTTP ${res.statusCode}).', retryable: true);
        if (res.statusCode == 400 || res.statusCode == 422) {
          String? msg;
          try {
            msg = (jsonDecode(res.body) as Map)['message'] as String?;
          } catch (_) {}
          throw TranslationError('input', msg ?? 'The translation service could not process this text.');
        }
        if (res.statusCode < 200 || res.statusCode >= 300)
          throw TranslationError('server', 'The translation service refused the request (HTTP ${res.statusCode}).');
        try {
          return jsonDecode(utf8.decode(res.bodyBytes));
        } catch (_) {
          throw TranslationError('bad-response', 'The translation service sent an unreadable response.');
        }
      } catch (e) {
        TranslationError err;
        if (signal?.aborted ?? false) {
          err = TranslationError('aborted', 'Translation cancelled.');
        } else if (e is TimeoutException) {
          err = TranslationError('timeout', 'The translation service did not answer within ${(timeoutMs / 1000).round()} s.', retryable: true);
        } else if (e is TranslationError) {
          err = e;
        } else {
          err = TranslationError('network', 'Could not reach the translation service. Check your connection.', retryable: true, cause: e);
        }
        if (err.retryable && attempt < retries) {
          attempt++;
          await Future<void>.delayed(Duration(milliseconds: 600 * attempt));
          continue;
        }
        throw err;
      } finally {
        offAbort();
      }
    }
  }

  Future<RemoteStatus> status() async {
    if (!configured) return RemoteStatus(available: false, reason: 'not-configured');
    try {
      final caps = await _request('/v1/capabilities');
      if (caps is! Map || caps['signLanguages'] is! List) throw TranslationError('bad-response', 'Invalid capabilities response.');
      _caps = Map<String, dynamic>.from(caps);
      return RemoteStatus(
        available: true,
        signLanguages: (caps['signLanguages'] as List).map((e) => Map<String, dynamic>.from(e as Map)).toList(),
        name: caps['name'] as String?,
      );
    } catch (e) {
      final code = e is TranslationError ? e.code : 'network';
      return RemoteStatus(available: false, reason: code, message: e is TranslationError ? e.message : e.toString());
    }
  }

  bool supports(String signLanguage, String? inputLanguage) {
    if (_caps == null) return false;
    return (_caps!['signLanguages'] as List).any(
      (l) => l['code'] == signLanguage && ((l['inputLanguages'] as List?) ?? const []).any((i) => (inputLanguage ?? 'en').startsWith(i as String)),
    );
  }

  Future<TranslationResult> translate({required String text, String inputLanguage = 'en', String signLanguage = 'ase', CancelSignal? signal}) async {
    final src = validateInput(text);
    final r = validateResult(
      await _request('/v1/translate', method: 'POST', body: {'text': src, 'inputLanguage': inputLanguage, 'signLanguage': signLanguage}, signal: signal),
    );
    final eng = r['engine'] as Map?;
    return TranslationResult(
      engineId: id,
      engineLabel: eng?['name'] != null ? '${eng!['name']}${eng['version'] != null ? ' ${eng['version']}' : ''}' : label,
      isDemo: false,
      sourceText: src,
      inputLanguage: inputLanguage,
      signLanguage: signLanguage,
      tokens: (r['tokens'] as List)
          .map((t) => Token(gloss: t['gloss'] as String, type: t['type'] as String, text: t['text'] as String?, source: t['source'] as String?))
          .toList(),
      nmm: ((r['nmm'] as List?) ?? const []).map((n) => Nmm(n['type'] as String, n['from'] as int, n['to'] as int)).toList(),
      animations: r['animations'] is Map ? Map<String, dynamic>.from(r['animations'] as Map) : null,
      notes: r['notes'] is List ? (r['notes'] as List).whereType<String>().take(10).toList() : <String>[],
    );
  }
}
