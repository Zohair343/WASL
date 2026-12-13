import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../lessons.dart';
import '../nav.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../ui/chrome.dart';
import '../ui/kit.dart';
import '../ui/lists.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});
  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  final TextEditingController _q = TextEditingController();

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final store = app.store;
    final all = store.history();
    final q = _q.text.toLowerCase();
    final list = all
        .where((x) => q.isEmpty || (x['text'] as String).toLowerCase().contains(q) || ((x['gloss'] as String?) ?? '').toLowerCase().contains(q))
        .toList();
    return Screen(
      title: app.t('tr.history'),
      back: true,
      navTab: 'translate',
      right: GhostButton(icon: LucideIcons.trash2, label: app.t('common.clear'), disabled: all.isEmpty, onTap: () => _confirm(app)),
      children: [
        T('Stored only on this device. Up to 200 recent translations are kept.', size: 13, color: AppColors.textMuted),
        SearchField(controller: _q, onChanged: (_) => setState(() {}), placeholder: 'Search history'),
        if (list.isNotEmpty)
          Group(
            children: [
              for (final x in list)
                Builder(
                  builder: (context) {
                    final saved = store.isSaved(x['text'] as String, x['signLanguage'] as String);
                    return ListRow(
                      title: x['text'] as String,
                      sub: '${x['gloss'] ?? ''} · ${timeAgo(x['at'] as int)}${x['isDemo'] == true ? ' · demo' : ''}',
                      chevron: false,
                      onTap: () => Nav.goTab('translate', text: x['text'] as String),
                      right: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 4,
                        children: [
                          IconBtn(
                            icon: LucideIcons.star,
                            label: saved ? 'Saved' : 'Save',
                            active: saved,
                            size: 38,
                            filled: false,
                            onTap: () {
                              if (saved) {
                                store.unsaveText(x['text'] as String, x['signLanguage'] as String);
                              } else {
                                final rest = Map<String, dynamic>.from(x)
                                  ..remove('id')
                                  ..remove('at');
                                store.save(rest);
                              }
                              app.toast(saved ? 'Removed from saved' : 'Saved');
                              setState(() {});
                            },
                          ),
                          IconBtn(
                            icon: LucideIcons.trash2,
                            label: 'Delete from history',
                            size: 38,
                            filled: false,
                            onTap: () {
                              store.removeHistory(x['id'] as String);
                              setState(() {});
                            },
                          ),
                        ],
                      ),
                    );
                  },
                ),
            ],
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 30),
            child: T(
              q.isNotEmpty ? 'Nothing in your history matches.' : 'Your translations will appear here.',
              size: 14,
              color: AppColors.textMuted,
              textAlign: TextAlign.center,
            ),
          ),
      ],
    );
  }

  void _confirm(AppState app) {
    showWaslDialog(
      context,
      title: 'Clear history?',
      actions: (close) => [
        DialogAction(app.t('common.cancel'), close),
        DialogAction('Clear history', () {
          app.store.clearHistory();
          close();
          app.toast('History cleared');
          setState(() {});
        }, kind: 'danger'),
      ],
      child: T('This deletes all translation history on this device. Saved translations are kept.', size: 14, color: AppColors.textMuted),
    );
  }
}
