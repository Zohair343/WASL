// Speech services.
//  * Read-aloud: flutter_tts (device text-to-speech).
//  * Voice input: speech_to_text (platform speech recognition). Reports "unavailable"
//    instead of failing when the device has no recognition service.
import 'dart:async';

import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

final FlutterTts _tts = FlutterTts();
bool _ttsReady = false;

Future<void> _initTts() async {
  if (_ttsReady) return;
  _ttsReady = true;
  try {
    await _tts.setSpeechRate(0.5); // expo-speech rate 0.95 ~ near-normal speed; flutter_tts 0.5 = normal on Android/iOS
  } catch (_) {}
}

Future<bool> speak(String text, [String lang = 'en-US']) async {
  final t = text.trim();
  if (t.isEmpty) return false;
  try {
    await _initTts();
    await _tts.stop();
    await _tts.setLanguage(lang);
    await _tts.speak(t);
    return true;
  } catch (_) {
    return false;
  }
}

Future<void> stopSpeaking() async {
  try {
    await _tts.stop();
  } catch (_) {}
}

const speechErrors = {
  'permission-denied': 'Microphone permission was denied. Allow it in your phone’s settings, then try again.',
  'no-match': "We couldn't make out any words. Try again in a quieter place.",
  'network': 'Speech recognition needs a network connection on this device.',
  'busy': 'The speech recogniser is busy. Try again in a moment.',
  'audio': 'There was a problem with the microphone.',
  'timeout': 'No speech was detected.',
  'unavailable': 'Voice input is not available on this device. You can type instead.',
  'error': 'Speech recognition stopped unexpectedly.',
};

final SpeechToText _stt = SpeechToText();
bool _sttInit = false;
bool _sttAvailable = false;
void Function(String code)? _onErr;
void Function()? _onEnd;

/// Side-effect free status for display ('unknown' until voice input has been used once).
String listenStatus() => !_sttInit ? 'unknown' : (_sttAvailable ? 'available' : 'unavailable');

Future<bool> canListen() async {
  if (!_sttInit) {
    _sttInit = true;
    try {
      _sttAvailable = await _stt.initialize(onError: _handleError, onStatus: _handleStatus, debugLogging: false);
    } catch (_) {
      _sttAvailable = false;
    }
  }
  return _sttAvailable;
}

void _handleError(SpeechRecognitionError e) {
  final id = e.errorMsg;
  String? code;
  if (id.contains('permission')) {
    code = 'permission-denied';
  } else if (id.contains('no_match')) {
    code = 'no-match';
  } else if (id.contains('network')) {
    code = 'network';
  } else if (id.contains('busy')) {
    code = 'busy';
  } else if (id.contains('audio')) {
    code = 'audio';
  } else if (id.contains('timeout') || id.contains('no_speech')) {
    code = 'timeout';
  } else if (id.contains('aborted') || id.contains('cancel')) {
    code = null;
  } else {
    code = 'error';
  }
  if (code != null) _onErr?.call(code);
}

void _handleStatus(String s) {
  if (s == 'done' || s == 'notListening') {
    final f = _onEnd;
    _onEnd = null;
    f?.call();
  }
}

/// start({lang, onPartial, onFinal, onError, onEnd}) -> stop()
Future<void Function()> startListening({
  String lang = 'en-US',
  void Function(String)? onPartial,
  void Function(String)? onFinal,
  void Function(String)? onError,
  void Function()? onEnd,
}) async {
  if (!await canListen()) {
    onError?.call('unavailable');
    onEnd?.call();
    return () {};
  }
  _onErr = onError;
  _onEnd = onEnd;
  try {
    await _stt.listen(
      localeId: lang.replaceAll('-', '_'),
      listenOptions: SpeechListenOptions(partialResults: true, listenMode: ListenMode.dictation, cancelOnError: true),
      onResult: (SpeechRecognitionResult r) {
        if (r.finalResult) {
          onFinal?.call(r.recognizedWords);
        } else {
          onPartial?.call(r.recognizedWords);
        }
      },
    );
  } catch (_) {
    onError?.call('error');
    _onEnd = null;
    onEnd?.call();
  }
  return () {
    try {
      _stt.stop();
    } catch (_) {}
  };
}
