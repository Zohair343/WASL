// Global app state: persisted settings, interface language + direction, the sign
// library and translation service, toasts. (Equivalent of AppContext.js.)
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../avatar/glb_model.dart';
import '../avatar/mesh.dart';
import '../avatar/render_worker.dart';
import '../brand.dart';
import '../engine/i18n.dart';
import '../engine/languages.dart';
import '../engine/signs/sign_library.dart';
import '../engine/store.dart';
import '../engine/translation/service.dart';
import '../services/legacy_migration.dart';

class AppState extends ChangeNotifier {
  AppState._(this.store, this.library, this.emblem, this.model, this.renderWorker) {
    settings = store.settings();
    onboarded = store.onboarded();
    I18n.setLang(settings.uiLang);
    service = TranslationService(
      library: library,
      endpoint: settings.endpoint.isNotEmpty ? settings.endpoint : brand.defaultEndpoint,
      timeoutMs: brand.timeoutMs,
    );
    _off = store.onChange((_) {
      settings = store.settings();
      onboarded = store.onboarded();
      I18n.setLang(settings.uiLang);
      notifyListeners();
    });
  }

  static Future<AppState> create() async {
    final store = Store.instance;
    await store.hydrate();
    await migrateLegacyStorage(store);
    final pack = jsonDecode(await rootBundle.loadString('assets/data/ase-demo.json')) as Map<String, dynamic>;
    final lib = SignLibrary()..loadPack(pack);
    PixelTexture? emblem;
    try {
      emblem = await _loadEmblem();
    } catch (_) {
      emblem = null;
    }
    AvatarModel? model;
    try {
      model = await AvatarModel.load((p) async => (await rootBundle.load(p)).buffer.asUint8List());
    } catch (_) {
      model = null; // fall back to the procedural AARIZ if the character files are missing or unreadable
    }
    RenderWorker? worker;
    if (model != null && !kIsWeb) {
      try {
        worker = await RenderWorker.spawn(model);
      } catch (_) {
        worker = null; // render on the UI isolate instead
      }
    }
    return AppState._(store, lib, emblem, model, worker);
  }

  /// The WASL "W" emblem for AARIZ's chest, box-filtered to 128x128 (rows top-to-bottom).
  static Future<PixelTexture> _loadEmblem() async {
    final data = await rootBundle.load('assets/brand/wasl-w.png');
    final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
    final img = (await codec.getNextFrame()).image;
    final bd = (await img.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!;
    final src = bd.buffer.asUint8List();
    const n = 128;
    final out = Uint8List(n * n * 4);
    final sx = img.width / n, sy = img.height / n;
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        var r = 0.0, g = 0.0, b = 0.0, a = 0.0, cnt = 0;
        final x0 = (x * sx).floor(), x1 = ((x + 1) * sx).ceil().clamp(x0 + 1, img.width);
        final y0 = (y * sy).floor(), y1 = ((y + 1) * sy).ceil().clamp(y0 + 1, img.height);
        for (var yy = y0; yy < y1; yy++) {
          for (var xx = x0; xx < x1; xx++) {
            final i = (yy * img.width + xx) * 4;
            final al = src[i + 3] / 255;
            r += src[i] * al;
            g += src[i + 1] * al;
            b += src[i + 2] * al;
            a += al;
            cnt++;
          }
        }
        final o = (y * n + x) * 4;
        if (a > 0) {
          out[o] = (r / a).round();
          out[o + 1] = (g / a).round();
          out[o + 2] = (b / a).round();
        }
        out[o + 3] = (a / cnt * 255).round();
      }
    }
    return PixelTexture(n, n, out);
  }

  final Store store;
  final SignLibrary library;
  final PixelTexture? emblem;

  /// The skinned character (null -> procedural AARIZ).
  final AvatarModel? model;

  /// Background renderer for [model] (null on web / when isolates are unavailable).
  final RenderWorker? renderWorker;
  late TranslationService service;
  late Settings settings;
  late bool onboarded;
  String? toastMsg;
  Timer? _toastTimer;
  void Function()? _off;

  String get lang => settings.uiLang;
  bool get isRTL => settings.uiLang == 'ur';
  bool get reducedMotion => settings.reducedMotion;
  SignLanguage get language => getLanguage(settings.signLanguage);
  String t(String key, [Map<String, String>? params]) => I18n.t(key, params);

  void update(Map<String, dynamic> patch) => store.updateSettings(patch);

  void setOnboarded([bool v = true]) {
    store.setOnboarded(v);
    onboarded = v;
    notifyListeners();
  }

  void toast(String msg, [int ms = 2600]) {
    _toastTimer?.cancel();
    toastMsg = msg;
    notifyListeners();
    _toastTimer = Timer(Duration(milliseconds: ms), () {
      toastMsg = null;
      notifyListeners();
    });
  }

  @override
  void dispose() {
    _off?.call();
    _toastTimer?.cancel();
    super.dispose();
  }
}

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);

  static AppState of(BuildContext context) {
    final s = context.dependOnInheritedWidgetOfExactType<AppScope>();
    assert(s != null, 'AppScope missing');
    return s!.notifier!;
  }

  /// Read without subscribing to rebuilds.
  static AppState read(BuildContext context) => context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}

extension AppContext on BuildContext {
  AppState get app => AppScope.of(this);
}
