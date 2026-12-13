// Client for FYP_Backend/llm_server.py (POST /v1/sentence). The Gemini key stays on that server; the app
// sends only gloss words + confidences (never video or images) - the same payload live_llm.py gives Gemini.
//
// Configure at build time (no key is ever compiled in):
//   flutter build apk --release --dart-define=WASL_LLM_URL=https://your-host.example
//   optional: --dart-define=WASL_LLM_TOKEN=...   (a deterrent only; see docs)
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'sentence_session.dart';
import 'sign_segmenter.dart';

const String kLlmUrl = String.fromEnvironment('WASL_LLM_URL');
const String kLlmToken = String.fromEnvironment('WASL_LLM_TOKEN');

/// Same rule as the app's translation-service setting: HTTPS only; plain HTTP for local development hosts.
bool isValidLlmEndpoint(String url) {
  final u = Uri.tryParse(url);
  if (u == null || !u.hasScheme || u.host.isEmpty) return false;
  return u.scheme == 'https' || (u.scheme == 'http' && const ['localhost', '127.0.0.1', '10.0.2.2'].contains(u.host));
}

class SentenceClient {
  SentenceClient({String? endpoint, String? token, http.Client? client, this.timeout = const Duration(seconds: 60)})
    : endpoint = (endpoint ?? kLlmUrl).replaceAll(RegExp(r'/+$'), ''),
      token = token ?? kLlmToken,
      _client = client ?? http.Client();

  final String endpoint, token;
  final Duration timeout;
  final http.Client _client;

  /// Output language of the sentence: 'en' (default) or 'ur'. For 'ur' the server translates the validated English
  /// sentence; if no Urdu translation comes back the English sentence is used.
  String language = 'en';

  bool get configured => isValidLlmEndpoint(endpoint);

  static Map<String, dynamic> payload(List<List<GlossScore>> slots, {String language = 'en'}) => {
    if (language != 'en') 'lang': language,
    'slots': [
      for (final s in slots)
        [
          for (final g in s) {'gloss': g.gloss, 'confidence': g.confidence},
        ],
    ],
  };

  /// Returns null on any failure. [abort] completing cancels the request.
  Future<SentenceResult?> build(List<List<GlossScore>> slots, Future<void> abort) async {
    if (!configured || slots.isEmpty) return null;
    final trigger = Completer<void>();
    unawaited(abort.then((_) => trigger.isCompleted ? null : trigger.complete()));
    final req = http.AbortableRequest('POST', Uri.parse('$endpoint/v1/sentence'), abortTrigger: trigger.future)
      ..headers.addAll({
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        if (token.isNotEmpty) 'X-WASL-Token': token,
      })
      ..body = jsonEncode(payload(slots, language: language));
    try {
      final res = await _client.send(req).then(http.Response.fromStream).timeout(timeout);
      if (res.statusCode != 200) return null;
      final j = jsonDecode(utf8.decode(res.bodyBytes));
      if (j is! Map || j['sentence'] is! String) return null;
      var text = j['sentence'] as String;
      final tr = j['translation'];
      if (language == 'ur' && tr is Map && tr['lang'] == 'ur' && tr['text'] is String && (tr['text'] as String).trim().isNotEmpty) {
        text = (tr['text'] as String).trim(); // Urdu requested and delivered
      }
      return SentenceResult(
        sentence: text,
        fallback: j['fallback'] != false, // anything but an explicit `false` is treated as "LLM not used"
        chosen: j['chosen'] is List ? (j['chosen'] as List).whereType<String>().toList() : const [],
      );
    } catch (_) {
      return null;
    }
  }

  void close() => _client.close();
}
