// Non-signer mode: Text -> Sign. AARIZ is the main visual; the composer sits
// beneath him with quick phrases, voice input and Translate to Sign.
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show LengthLimitingTextInputFormatter;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:share_plus/share_plus.dart';

import '../avatar/avatar_stage.dart';
import '../avatar/controller.dart';
import '../engine/avatar/timeline.dart';
import '../engine/translation/engine.dart';
import '../nav.dart';
import '../services/speech.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../ui/chrome.dart';
import '../ui/kit.dart';
import '../ui/player.dart';

const _phrases = [
  ('tr.phrase.hello', 'Hello'),
  ('tr.phrase.thanks', 'Thank you'),
  ('tr.phrase.how', 'How are you?'),
  ('tr.phrase.help', 'I need help'),
  ('tr.phrase.name', 'What is your name?'),
];

class TranslateScreen extends StatefulWidget {
  const TranslateScreen({super.key});
  @override
  State<TranslateScreen> createState() => _TranslateScreenState();
}

class _TranslateScreenState extends State<TranslateScreen> {
  final TextEditingController _text = TextEditingController();
  bool _busy = false;
  TranslationResult? _result;
  Map<String, dynamic>? _error; // {code, message, src}
  PlayItem? _caption;
  bool _listening = false;
  bool _saved = false;
  void Function()? _stopListening;
  CancelSignal? _abort;

  @override
  void initState() {
    super.initState();
    Nav.translateText.addListener(_consumeParam);
    WidgetsBinding.instance.addPostFrameCallback((_) => _consumeParam());
  }

  void _consumeParam() {
    final t = Nav.translateText.value;
    if (t == null || !mounted) return;
    Nav.translateText.value = null;
    _text.text = t;
    _translate(t);
  }

  @override
  void dispose() {
    Nav.translateText.removeListener(_consumeParam);
    _stopListening?.call();
    _abort?.abort();
    _text.dispose();
    super.dispose();
  }

  Map<String, dynamic> _entryOf(TranslationResult r) => {
    'text': r.sourceText,
    'signLanguage': r.signLanguage,
    'inputLanguage': r.inputLanguage,
    'gloss': r.items.map((i) => i.label).join(' '),
    'isDemo': r.isDemo,
    'engine': r.engineLabel,
  };

  String _gloss(TranslationResult r) => r.tokens.map((x) => x.type == 'fingerspell' ? 'fs-${x.gloss}' : x.gloss).join(' ');

  Future<void> _translate([String? srcIn, String? forceMode]) async {
    final app = AppScope.read(context);
    final src = srcIn ?? _text.text;
    _stopListening?.call();
    if (src.trim().isEmpty) {
      setState(() => _error = {'code': 'empty', 'message': app.t('tr.empty')});
      return;
    }
    if (RegExp('[؀-ۿ]').hasMatch(src) && !RegExp('[a-z]', caseSensitive: false).hasMatch(src)) {
      setState(() => _error = {'code': 'urdu', 'message': app.t('tr.urduInput')});
      return;
    }
    _abort?.abort();
    final ac = CancelSignal();
    _abort = ac;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await app.service.translate(
        text: src,
        inputLanguage: app.language.inputLanguages.first.code,
        signLanguage: app.language.code,
        mode: forceMode ?? app.settings.mode,
        signal: ac,
      );
      if (!identical(_abort, ac) || !mounted) return;
      setState(() {
        _result = r;
        _saved = app.store.isSaved(r.sourceText, r.signLanguage);
      });
      app.store.addHistory(_entryOf(r));
      avatar.play(r.items, r.nmm.map((n) => NmmRange(n.type, n.from, n.to)).toList());
    } on TranslationError catch (e) {
      if (e.code == 'aborted') return;
      if (mounted) setState(() => _error = {'code': e.code, 'message': e.message, 'retryable': e.retryable, 'src': src});
    } catch (e) {
      if (mounted) setState(() => _error = {'code': 'unknown', 'message': e.toString(), 'src': src});
    } finally {
      if (mounted && identical(_abort, ac)) setState(() => _busy = false);
    }
  }

  Future<void> _mic() async {
    final app = AppScope.read(context);
    if (_listening) {
      _stopListening?.call();
      return;
    }
    if (!await canListen()) {
      app.toast(speechErrors['unavailable']!, 4500);
      return;
    }
    setState(() => _listening = true);
    final before = _text.text;
    _stopListening = await startListening(
      lang: app.language.inputLanguages.first.speech,
      onPartial: (t) => setState(() => _text.text = t),
      onFinal: (t) => setState(() => _text.text = t),
      onError: (code) {
        if (_text.text.isEmpty) _text.text = before;
        app.toast(speechErrors[code] ?? speechErrors['error']!, 4500);
      },
      onEnd: () {
        if (mounted) setState(() => _listening = false);
        _stopListening = null;
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final isRTL = app.isRTL;
    final r = _result;
    final lang = app.language;
    final settings = app.settings;
    final source = (_caption != null && r != null && _caption!.token != null && _caption!.token! < r.tokens.length) ? r.tokens[_caption!.token!].source : null;
    List<InlineSpan>? subSpans;
    if (r != null && source != null && source.isNotEmpty) {
      final re = RegExp('(\\b${RegExp.escape(source)}\\b)', caseSensitive: false);
      final parts = <String>[];
      var last = 0;
      for (final m in re.allMatches(r.sourceText)) {
        parts.add(r.sourceText.substring(last, m.start));
        parts.add(m.group(0)!);
        last = m.end;
      }
      parts.add(r.sourceText.substring(last));
      subSpans = [
        for (var i = 0; i < parts.length; i++)
          i.isOdd ? tspan(parts[i], weight: 'bold', size: 13.5, color: AppColors.gold) : tspan(parts[i], weight: 'semibold', size: 13.5),
      ];
    }
    return Screen(
      brandHeader: true,
      scroll: false,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
      right: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          Container(
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppColors.glassFill,
              borderRadius: BorderRadius.circular(Radii.pill),
              border: Border.all(color: AppColors.glassLine),
            ),
            child: T(app.t('tr.title'), weight: 'semibold', size: 12, color: AppColors.textMuted),
          ),
          IconBtn(icon: LucideIcons.history, label: app.t('tr.history'), size: 40, onTap: () => Nav.push('/history')),
        ],
      ),
      children: [
        Expanded(
          child: AvatarStage(
            framing: settings.framing,
            children: [
              Positioned(
                top: 12,
                left: isRTL ? null : 12,
                right: isRTL ? 12 : null,
                child: settings.mode == 'demo'
                    ? WBadge(tone: 'demo', icon: LucideIcons.info, label: '${app.t('common.demo')} · ${lang.short}')
                    : const SizedBox.shrink(),
              ),
              if (_caption != null && settings.captions)
                Positioned(
                  top: 12,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                      decoration: BoxDecoration(
                        color: const Color.fromRGBO(18, 21, 19, 0.72),
                        borderRadius: BorderRadius.circular(Radii.pill),
                        border: Border.all(color: AppColors.glassLineStrong),
                      ),
                      child: T(_caption!.label, weight: 'bold', size: 14, style: const TextStyle(letterSpacing: 1)),
                    ),
                  ),
                ),
              if (r != null)
                Positioned(
                  bottom: 14,
                  left: 12,
                  right: 12,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color.fromRGBO(18, 21, 19, 0.74),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: AppColors.hairline),
                      ),
                      child: subSpans != null
                          ? T('', size: 13.5, textAlign: TextAlign.center, spans: subSpans)
                          : T(r.sourceText, weight: 'semibold', size: 13.5, textAlign: TextAlign.center),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const Playbar(),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            if (r != null)
              Glass(
                radius: Radii.pill,
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
                child: Row(
                  spacing: 2,
                  children: [
                    Expanded(
                      child: SignChips(items: r.items, onCaption: (c) => setState(() => _caption = c)),
                    ),
                    IconBtn(icon: LucideIcons.info, label: app.t('tr.about'), size: 38, filled: false, onTap: () => _showInfo(app, r)),
                    IconBtn(
                      icon: LucideIcons.star,
                      label: app.t('tr.save'),
                      size: 38,
                      filled: false,
                      active: _saved,
                      onTap: () {
                        if (app.store.isSaved(r.sourceText, r.signLanguage)) {
                          app.store.unsaveText(r.sourceText, r.signLanguage);
                          setState(() => _saved = false);
                          app.toast(app.t('tr.unsaved'));
                        } else {
                          app.store.save(_entryOf(r));
                          setState(() => _saved = true);
                          app.toast(app.t('tr.saved'));
                        }
                      },
                    ),
                    IconBtn(
                      icon: LucideIcons.share2,
                      label: 'Share',
                      size: 38,
                      filled: false,
                      onTap: () => SharePlus.instance.share(
                        ShareParams(text: '${r.sourceText}\n${lang.short} gloss: ${_gloss(r)}${r.isDemo ? '\n(WASL demo – unverified)' : ''}'),
                      ),
                    ),
                  ],
                ),
              ),
            if (r != null && (r.isDemo || r.missing.isNotEmpty))
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Row(
                  spacing: 6,
                  children: [
                    if (r.isDemo)
                      WBadge(tone: 'demo', icon: LucideIcons.info, label: '${app.t('common.demo')} · unverified')
                    else
                      WBadge(tone: 'ok', label: r.engineLabel),
                    if (r.missing.isNotEmpty) WBadge(label: '${r.missing.length} ${app.t('tr.noAnim')}'),
                    if (settings.showGloss)
                      Expanded(
                        child: Directionality(
                          textDirection: TextDirection.ltr,
                          child: T(_gloss(r), size: 12, color: AppColors.textFaint, maxLines: 1, textAlign: isRTL ? TextAlign.left : TextAlign.right),
                        ),
                      ),
                  ],
                ),
              ),
            if (_error != null)
              Notice(
                tone: (_error!['code'] == 'empty' || _error!['code'] == 'urdu') ? 'warning' : 'error',
                icon: LucideIcons.info,
                text: _error!['message'] as String,
                child: (settings.mode == 'remote' && _error!['src'] != null)
                    ? Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: T(
                          app.t('tr.useDemo'),
                          weight: 'bold',
                          size: 13,
                          color: AppColors.primaryText,
                          onTap: () => _translate(_error!['src'] as String, 'demo'),
                        ),
                      )
                    : null,
              ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                spacing: 8,
                children: [
                  for (final p in _phrases)
                    WChip(
                      label: app.t(p.$1),
                      onTap: () {
                        _text.text = p.$2;
                        _translate(p.$2);
                      },
                    ),
                ],
              ),
            ),
            Glass(
              strong: true,
              radius: 26,
              padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 6),
              child: Row(
                spacing: 4,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 36, maxHeight: 96),
                      child: TextField(
                        controller: _text,
                        onChanged: (_) => setState(() {}),
                        inputFormatters: [LengthLimitingTextInputFormatter(maxInputChars)],
                        maxLines: null,
                        textInputAction: TextInputAction.go,
                        onSubmitted: (_) => _translate(),
                        textAlign: isRTL ? TextAlign.right : TextAlign.start,
                        style: TextStyle(fontFamily: Fonts.sans, fontWeight: FontWeight.w500, fontSize: 15.5, color: AppColors.text),
                        cursorColor: AppColors.primaryText,
                        decoration: InputDecoration(
                          border: InputBorder.none,
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          hintText: _listening ? app.t('tr.listening') : app.t('tr.placeholder'),
                          hintStyle: TextStyle(fontFamily: Fonts.sans, fontWeight: FontWeight.w500, fontSize: 15.5, color: AppColors.textFaint),
                        ),
                      ),
                    ),
                  ),
                  if (_text.text.length > maxInputChars * 0.8) T('${_text.text.length}/$maxInputChars', size: 11, color: AppColors.textFaint),
                  if (_text.text.isNotEmpty)
                    IconBtn(icon: LucideIcons.eraser, label: app.t('common.clear'), size: 40, filled: false, onTap: () => setState(() => _text.clear())),
                  IconBtn(
                    icon: _listening ? LucideIcons.micOff : LucideIcons.mic,
                    label: _listening ? app.t('tr.stopListening') : app.t('tr.mic'),
                    size: 40,
                    color: _listening ? AppColors.accentText : AppColors.primaryText,
                    onTap: _mic,
                  ),
                  IconBtn(
                    icon: LucideIcons.hand,
                    label: app.t('tr.button'),
                    size: 40,
                    color: const Color(0xFFF3EDE1),
                    disabled: _busy,
                    background: AppColors.primary,
                    onTap: _translate,
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  void _showInfo(AppState app, TranslationResult r) {
    showWaslDialog(
      context,
      title: app.t('tr.about'),
      actions: (close) => [DialogAction(app.t('common.close'), close, kind: 'primary')],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          T(
            '',
            size: 13.5,
            spans: [
              tspan('Gloss: ', size: 13.5, color: AppColors.textFaint),
              tspan(_gloss(r), weight: 'bold', size: 13.5),
            ],
          ),
          for (final n in [...r.notes, app.t('tr.vocabNote')])
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: T('• $n', size: 13, color: AppColors.textMuted),
            ),
        ],
      ),
    );
  }
}
