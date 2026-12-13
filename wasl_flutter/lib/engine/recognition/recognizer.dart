// Sign recognition contract (camera -> text). DemoRecognizer does NOT look at
// the video: it returns sample phrases so the user flow can be demonstrated,
// and every result is labelled as simulated in the UI. A real recognizer (PSL
// model / service) replaces it without touching the UI.
import 'dart:async';

import '../translation/engine.dart';

const _samples = {
  'en': ['I need a doctor.', 'Where is the hospital?', 'How much does this cost?', 'Thank you for your help.', 'Please wait for me.', 'My name is Ali.'],
  'ur': ['مجھے ڈاکٹر کی ضرورت ہے۔', 'ہسپتال کہاں ہے؟', 'اس کی قیمت کتنی ہے؟', 'آپ کی مدد کا شکریہ۔', 'براہِ کرم میرا انتظار کریں۔', 'میرا نام علی ہے۔'],
};

class RecognitionResult {
  RecognitionResult({required this.text, required this.isDemo, required this.engine, this.confidence, required this.notes});
  final String text, engine;
  final bool isDemo;
  final double? confidence;
  final List<String> notes;
}

class DemoRecognizer {
  final String id = 'demo';
  final bool isDemo = true;
  final String label = 'Demo (simulated)';
  int _i = 0;

  void attach() {}
  void detach() {}

  Future<RecognitionResult> recognize({String lang = 'en', CancelSignal? signal}) async {
    final done = Completer<void>();
    final timer = Timer(const Duration(milliseconds: 1100), () => done.isCompleted ? null : done.complete());
    final off = signal?.onAbort(() {
      timer.cancel();
      if (!done.isCompleted) done.completeError(TranslationError('aborted', 'Aborted'));
    });
    try {
      await done.future;
    } finally {
      off?.call();
    }
    final list = _samples[lang] ?? _samples['en']!;
    final text = list[_i++ % list.length];
    return RecognitionResult(text: text, isDemo: true, engine: label, notes: const ['Simulated result — live PSL recognition is not connected.']);
  }
}
