// One-time import of data stored by the previous React Native build (same
// application id, so the old private storage is readable by this app):
//   Android: RKStorage SQLite database (AsyncStorage)
//   iOS:     RCTAsyncLocalStorage_V1/manifest.json
// Keys ("wasl.v1.*") and JSON values are identical, so settings, onboarding state,
// history, saved phrases, favourites, progress and quiz best carry over.
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../engine/store.dart';

const _channel = MethodChannel('app.wasl/legacy_storage');

/// Returns the number of imported entries (0 when there was nothing to import).
Future<int> migrateLegacyStorage(Store store) async {
  if (kIsWeb) return 0;
  try {
    final raw = await _channel.invokeMethod<Map<Object?, Object?>>('readLegacyStorage', {'prefix': 'wasl.v1.'});
    if (raw == null || raw.isEmpty) return 0;
    final entries = {for (final e in raw.entries) e.key as String: e.value as String};
    store.importLegacy(entries);
    return entries.length;
  } on MissingPluginException {
    return 0; // platform without the legacy channel (web, desktop, tests)
  } catch (_) {
    return 0;
  }
}
