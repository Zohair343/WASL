// Lets screens wait for the opening splash to start leaving (e.g. AARIZ's turn).
import 'dart:async';

class SplashSignal {
  static Completer<void> _gone = Completer<void>();
  static bool _done = false;
  static Future<void> get whenGone => _gone.future;
  static bool get isGone => _done;
  static void markGone() {
    if (!_done) {
      _done = true;
      _gone.complete();
    }
  }

  /// For tests.
  static void reset() {
    _gone = Completer<void>();
    _done = false;
  }
}
