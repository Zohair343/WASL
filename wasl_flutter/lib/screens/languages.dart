import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../engine/languages.dart';
import '../services/speech.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../ui/chrome.dart';
import '../ui/kit.dart';
import '../ui/lists.dart';

List<Capability> capabilityMatrix(AppState app) {
  final remoteStatus = app.settings.mode == 'remote' ? app.service.remoteStatus : null;
  return signLanguages.map((l) {
    final installed = app.library.packs.values.where((p) => p.meta['signLanguage'] == l.code).toList();
    final entries = installed.fold<int>(0, (n, p) => n + p.signs.length);
    final remote = (remoteStatus?.available ?? false) && remoteStatus!.signLanguages.any((s) => s['code'] == l.code);
    final demo = l.code == 'ase' && installed.isNotEmpty;
    final translation = remote ? 'remote' : (demo ? 'demo' : null);
    final animation = installed.isNotEmpty
        ? (installed.any((p) => RegExp('UNVERIFIED', caseSensitive: false).hasMatch((p.meta['verification'] as String?) ?? ''))
              ? 'unverified-demo'
              : 'installed')
        : 'none';
    return Capability(l, entries, animation, translation, translation != null && (installed.isNotEmpty || remote));
  }).toList();
}

class LanguagesScreen extends StatelessWidget {
  const LanguagesScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final rows = capabilityMatrix(app);
    Widget cap(bool ok, String text) => WBadge(tone: ok ? 'ok' : 'default', icon: ok ? LucideIcons.check : LucideIcons.x, label: text);
    return Screen(
      title: app.t('set.signLanguage'),
      back: true,
      navTab: 'settings',
      children: [
        T(
          'Sign languages are distinct languages with their own grammar — not signed versions of spoken languages. Only languages with an installed translation engine and animation library can be selected.',
          size: 13,
          color: AppColors.textMuted,
        ),
        Group(
          children: [
            for (final r in rows)
              ListRow(
                lead: r.lang.short.length > 4 ? r.lang.short.substring(0, 4) : r.lang.short,
                tone: r.selectable ? 'green' : 'gold',
                chevron: false,
                title: '${r.lang.name}${r.lang.code == app.settings.signLanguage ? '  ✓' : ''}',
                sub: '${r.lang.region} · input: ${r.lang.inputLanguages.map((i) => i.name).join(', ')}',
                onTap: () {
                  if (!r.selectable) {
                    app.toast("${r.lang.name} isn't available yet: no translation engine or animation assets are installed.", 4000);
                    return;
                  }
                  app.update({'signLanguage': r.lang.code, 'inputLanguage': r.lang.inputLanguages.first.code});
                  app.toast('${r.lang.short} selected');
                  Navigator.of(context).maybePop();
                },
                right: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  spacing: 4,
                  children: [
                    cap(
                      r.translation != null,
                      r.translation == 'remote'
                          ? 'Service'
                          : r.translation == 'demo'
                          ? 'Demo'
                          : 'No engine',
                    ),
                    cap(r.dictionaryEntries > 0, r.dictionaryEntries > 0 ? '${r.dictionaryEntries} signs' : 'No signs'),
                  ],
                ),
              ),
          ],
        ),
        Glass(
          padding: const EdgeInsets.all(14),
          child: Builder(
            builder: (context) {
              final st = listenStatus();
              return T(
                '',
                size: 13,
                color: AppColors.textMuted,
                spans: [
                  tspan('Voice input: ', weight: 'bold', size: 13, color: AppColors.textMuted),
                  tspan(
                    st == 'available'
                        ? "available through this device's speech recognition service."
                        : st == 'unavailable'
                        ? 'not available on this device (no speech recognition service found).'
                        : "uses this device's speech recognition service; it is checked the first time you tap the microphone.",
                    size: 13,
                    color: AppColors.textMuted,
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}
