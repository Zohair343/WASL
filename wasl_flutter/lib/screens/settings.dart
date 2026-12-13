import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../brand.dart';
import '../nav.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../ui/chrome.dart';
import '../ui/kit.dart';
import '../ui/lists.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final s = app.settings;
    final store = app.store;
    final align = app.isRTL ? TextAlign.right : TextAlign.left;
    return Screen(
      title: app.t('set.title'),
      children: [
        Glass(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              T(app.t('set.language'), weight: 'bold', size: 15, textAlign: align),
              T(app.t('set.languageHint'), size: 12.5, color: AppColors.textMuted, textAlign: align),
              Segmented<String>(
                value: s.uiLang,
                onChange: (v) => app.update({'uiLang': v}),
                label: app.t('set.language'),
                options: const [('en', 'English', null), ('ur', 'اردو', null)],
              ),
            ],
          ),
        ),
        Glass(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              T(app.t('set.mode'), weight: 'bold', size: 15, textAlign: align),
              Segmented<String>(
                value: s.userMode,
                onChange: (v) => app.update({'userMode': v}),
                label: app.t('set.mode'),
                options: [('signer', app.t('set.signer'), LucideIcons.camera), ('nonSigner', app.t('set.nonSigner'), LucideIcons.keyboard)],
              ),
            ],
          ),
        ),
        Group(
          children: [
            SwitchRow(title: app.t('set.motion'), sub: app.t('set.motionHint'), value: s.reducedMotion, onChange: (v) => app.update({'reducedMotion': v})),
            ListRow(icon: LucideIcons.sparkles, tone: 'gold', title: app.t('set.replayIntro'), onTap: () => Nav.push('/welcome')),
          ],
        ),
        SectionTitle(app.t('set.signing')),
        Group(
          children: [
            ListRow(
              icon: LucideIcons.globe,
              title: app.t('set.signLanguage'),
              sub: '${app.language.name} · ${app.t('common.demo')}',
              onTap: () => Nav.push('/languages'),
            ),
            ListRow(icon: LucideIcons.userRound, tone: 'warm', title: app.t('set.avatar'), sub: brand.avatarName, onTap: () => Nav.push('/avatar')),
            ListRow(
              icon: LucideIcons.server,
              title: app.t('set.service'),
              sub: s.mode == 'remote' ? (s.endpoint.isEmpty ? '—' : s.endpoint) : app.t('common.demo'),
              onTap: () => Nav.push('/service'),
            ),
            SwitchRow(title: app.t('set.captions'), sub: app.t('set.captionsHint'), value: s.captions, onChange: (v) => app.update({'captions': v})),
            SwitchRow(title: app.t('set.leftHanded'), sub: app.t('set.leftHandedHint'), value: s.leftHanded, onChange: (v) => app.update({'leftHanded': v})),
          ],
        ),
        SectionTitle(app.t('set.data')),
        Group(
          children: [
            ListRow(
              icon: LucideIcons.history,
              title: app.t('set.clearHistory'),
              sub: '${store.history().length}',
              chevron: false,
              onTap: () => _confirm(app, 'history'),
            ),
            ListRow(
              icon: LucideIcons.refreshCw,
              tone: 'warm',
              title: app.t('set.reset'),
              sub: app.t('set.resetHint'),
              chevron: false,
              onTap: () => _confirm(app, 'reset'),
            ),
          ],
        ),
        Group(
          children: [ListRow(icon: LucideIcons.info, tone: 'gold', title: app.t('set.about'), sub: app.t('set.aboutHint'), onTap: () => Nav.push('/about'))],
        ),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Column(
            spacing: 6,
            children: [
              Opacity(opacity: 0.85, child: Image.asset('assets/brand/ned-logo.webp', width: 34, height: 34)),
              T('${brand.appName} · ${brand.appNameUrdu} · 1.0.0', size: 12, color: AppColors.textFaint),
            ],
          ),
        ),
      ],
    );
  }

  void _confirm(AppState app, String kind) {
    final reset = kind == 'reset';
    showWaslDialog(
      context,
      title: reset ? app.t('set.reset') : app.t('set.clearHistory'),
      actions: (close) => [
        DialogAction(app.t('common.cancel'), close),
        DialogAction(reset ? app.t('set.reset') : app.t('common.clear'), () {
          close();
          if (reset) {
            app.store.resetAll();
            app.setOnboarded(false);
            Nav.key.currentState!.pushNamedAndRemoveUntil('/welcome', (r) => false);
          } else {
            app.store.clearHistory();
            app.toast(app.t('common.done'));
            setState(() {});
          }
        }, kind: 'danger'),
      ],
      child: T(reset ? app.t('set.resetHint') : '${app.t('set.clearHistory')}?', size: 14, color: AppColors.textMuted),
    );
  }
}
