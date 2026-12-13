// Translation service facade used by the UI. Picks an engine according to the
// user's mode, never silently substitutes the demo for a real service, and
// returns results already resolved against the animation library.
import '../signs/sign_library.dart';
import 'demo_engine.dart';
import 'engine.dart';
import 'remote_engine.dart';

class TranslationService {
  TranslationService({required this.library, String endpoint = '', int timeoutMs = 15000}) : demo = DemoEngine(library) {
    configure(endpoint: endpoint, timeoutMs: timeoutMs);
  }
  final SignLibrary library;
  final DemoEngine demo;
  late RemoteEngine remote;
  RemoteStatus? remoteStatus;

  void configure({String endpoint = '', int timeoutMs = 15000}) {
    remote = RemoteEngine(endpoint: endpoint, timeoutMs: timeoutMs);
    remoteStatus = null;
  }

  Future<RemoteStatus> checkRemote() async => remoteStatus = await remote.status();

  /// mode: 'demo' -> always the on-device demo; 'remote' -> the configured service only (errors surface).
  Future<TranslationResult> translate({
    required String text,
    required String inputLanguage,
    required String signLanguage,
    String mode = 'demo',
    CancelSignal? signal,
  }) async {
    final TranslationResult result;
    if (mode == 'remote') {
      if (!remote.configured) {
        throw TranslationError('unavailable', 'No translation service is configured. Add one in Settings → Translation service, or switch to demo mode.');
      }
      result = await remote.translate(text: text, inputLanguage: inputLanguage, signLanguage: signLanguage, signal: signal);
    } else {
      if (!demo.supports(signLanguage, inputLanguage)) {
        throw TranslationError('unsupported', 'Demo mode only covers English → ASL. No engine is installed for this language pair.');
      }
      result = await demo.translate(text: text, inputLanguage: inputLanguage, signLanguage: signLanguage, signal: signal);
    }
    if (result.animations != null) {
      final rejected = library.registerRemote(result.animations!);
      if (rejected.isNotEmpty) result.notes.add('${rejected.length} animation(s) from the service failed validation and were skipped.');
    }
    final r = library.resolveTokens(result.tokens);
    result.items = r.items;
    result.missing = r.missing;
    if (r.missing.isNotEmpty) result.notes.add('No animation available for: ${r.missing.join(', ')}. Shown as text only.');
    return result;
  }
}
