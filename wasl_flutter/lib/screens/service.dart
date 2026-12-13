import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../brand.dart';
import '../engine/translation/remote_engine.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../ui/chrome.dart';
import '../ui/kit.dart';
import '../ui/lists.dart';

class ServiceScreen extends StatefulWidget {
  const ServiceScreen({super.key});
  @override
  State<ServiceScreen> createState() => _ServiceScreenState();
}

class _ServiceScreenState extends State<ServiceScreen> {
  late final TextEditingController _ep = TextEditingController(text: AppScope.read(context).settings.endpoint);
  ({String kind, String? text})? status;

  @override
  void dispose() {
    _ep.dispose();
    super.dispose();
  }

  bool _save(AppState app) {
    final v = _ep.text.trim();
    if (v.isNotEmpty && !isValidEndpoint(v)) {
      setState(() => status = (kind: 'error', text: 'Enter a valid https:// URL.'));
      return false;
    }
    app.update({'endpoint': v});
    app.service.configure(endpoint: v, timeoutMs: brand.timeoutMs);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final s = app.settings;
    return Screen(
      title: app.t('set.service'),
      back: true,
      navTab: 'settings',
      children: [
        Group(
          children: [
            ListRow(
              icon: LucideIcons.smartphone,
              title: 'Demo mode (on-device)',
              sub: 'Rule-based English → ASL gloss approximation with the unverified demo vocabulary. Works offline. Nothing leaves the device.',
              chevron: false,
              right: s.mode == 'demo' ? Icon(LucideIcons.check, size: 20, color: AppColors.primaryText) : null,
              onTap: () => app.update({'mode': 'demo'}),
            ),
            ListRow(
              icon: LucideIcons.server,
              title: 'Translation service',
              sub: 'Send text to a WASL-compatible translation backend you trust.',
              chevron: false,
              right: s.mode == 'remote' ? Icon(LucideIcons.check, size: 20, color: AppColors.primaryText) : null,
              onTap: () {
                if (!isValidEndpoint(_ep.text.trim())) {
                  app.toast('Enter and save a service URL first');
                  return;
                }
                _save(app);
                app.update({'mode': 'remote'});
                app.service.checkRemote();
              },
            ),
          ],
        ),
        Glass(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              T('Service URL', weight: 'bold', size: 14),
              Container(
                constraints: const BoxConstraints(minHeight: 48),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: const Color.fromRGBO(18, 21, 19, 0.6),
                  borderRadius: BorderRadius.circular(Radii.md),
                  border: Border.all(color: AppColors.glassLineStrong),
                ),
                alignment: Alignment.centerLeft,
                child: TextField(
                  controller: _ep,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  textCapitalization: TextCapitalization.none,
                  style: TextStyle(fontFamily: Fonts.sans, fontWeight: FontWeight.w500, fontSize: 15, color: AppColors.text),
                  cursorColor: AppColors.primaryText,
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    isDense: true,
                    hintText: 'https://translate.example.org',
                    hintStyle: TextStyle(fontFamily: Fonts.sans, color: AppColors.textFaint),
                  ),
                ),
              ),
              T(
                'HTTPS only. The service must implement the WASL translation API (docs/TRANSLATION_API.md). No API keys are stored in the app.',
                size: 12.5,
                color: AppColors.textMuted,
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  PrimaryButton(
                    label: app.t('common.save'),
                    compact: true,
                    onTap: () {
                      if (_save(app)) {
                        app.toast('Saved');
                        setState(() => status = null);
                      }
                    },
                  ),
                  GhostButton(
                    icon: LucideIcons.refreshCw,
                    label: 'Test connection',
                    onTap: () async {
                      if (!_save(app)) return;
                      if (_ep.text.trim().isEmpty) {
                        setState(() => status = (kind: 'info', text: 'No URL entered.'));
                        return;
                      }
                      setState(() => status = (kind: 'busy', text: null));
                      final r = await app.service.checkRemote();
                      if (!mounted) return;
                      setState(
                        () => status = r.available
                            ? (
                                kind: 'ok',
                                text:
                                    'Connected${r.name != null ? ' to ${r.name}' : ''}. Sign languages: ${r.signLanguages.isEmpty ? 'none reported' : r.signLanguages.map((l) => l['code']).join(', ')}.',
                              )
                            : (kind: 'error', text: 'Not reachable: ${r.message ?? r.reason}'),
                      );
                    },
                  ),
                ],
              ),
              if (status?.kind == 'busy')
                Center(
                  child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: AppColors.primaryText)),
                ),
              if (status != null && status!.kind != 'busy')
                Notice(
                  tone: status!.kind == 'error' ? 'error' : 'info',
                  icon: status!.kind == 'error' ? LucideIcons.triangleAlert : LucideIcons.check,
                  text: status!.text,
                ),
            ],
          ),
        ),
        Notice(
          tone: 'info',
          icon: LucideIcons.shieldCheck,
          text:
              'Privacy: in service mode the text you translate is sent to the URL above. Speech audio is never sent by ${brand.appName} — only the recognised text.',
        ),
        Notice(
          icon: LucideIcons.info,
          text:
              'No public sign-language translation service is bundled or assumed. Until a service is connected, ${brand.appName} uses the clearly labelled demo mode.',
        ),
      ],
    );
  }
}
