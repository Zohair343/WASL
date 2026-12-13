import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../lessons.dart';
import '../nav.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../ui/chrome.dart';
import '../ui/kit.dart';
import '../ui/lists.dart';

class SavedScreen extends StatefulWidget {
  const SavedScreen({super.key});
  @override
  State<SavedScreen> createState() => _SavedScreenState();
}

class _SavedScreenState extends State<SavedScreen> {
  String tab = 'translations';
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
    final q = _q.text.toLowerCase();
    final list = store
        .saved()
        .where((x) => q.isEmpty || (x['text'] as String).toLowerCase().contains(q) || ((x['gloss'] as String?) ?? '').toLowerCase().contains(q))
        .toList();
    final signs = store.favSigns().map((id) => app.library.get(id)).whereType<Map<String, dynamic>>().toList();
    return Screen(
      title: app.t('home.saved'),
      navTab: 'home',
      right: GhostButton(icon: LucideIcons.history, label: app.t('tr.history'), onTap: () => Nav.push('/history')),
      children: [
        Segmented<String>(
          value: tab,
          onChange: (v) => setState(() => tab = v),
          label: 'Saved items',
          options: const [('translations', 'Translations', null), ('signs', 'Favourite signs', null)],
        ),
        if (tab == 'translations') ...[
          SearchField(controller: _q, onChanged: (_) => setState(() {}), placeholder: 'Search saved translations'),
          if (list.isNotEmpty)
            Group(
              children: [
                for (final x in list)
                  ListRow(
                    title: x['text'] as String,
                    sub: '${x['gloss'] ?? ''} · ${timeAgo(x['at'] as int)}${x['isDemo'] == true ? ' · demo' : ''}',
                    chevron: false,
                    onTap: () => Nav.goTab('translate', text: x['text'] as String),
                    right: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 4,
                      children: [
                        IconBtn(
                          icon: LucideIcons.play,
                          label: 'Replay',
                          size: 38,
                          filled: false,
                          onTap: () => Nav.goTab('translate', text: x['text'] as String),
                        ),
                        IconBtn(
                          icon: LucideIcons.trash2,
                          label: 'Remove from saved',
                          size: 38,
                          filled: false,
                          onTap: () {
                            store.unsave(x['id'] as String);
                            app.toast('Removed from saved');
                            setState(() {});
                          },
                        ),
                      ],
                    ),
                  ),
              ],
            )
          else
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 30),
              child: T(
                q.isNotEmpty ? 'No saved translations match your search.' : 'Saved translations appear here. Tap the star after translating.',
                size: 14,
                color: AppColors.textMuted,
                textAlign: TextAlign.center,
              ),
            ),
        ] else if (signs.isNotEmpty)
          Group(
            children: [
              for (final d in signs)
                ListRow(
                  lead: (d['gloss'] as String)[0],
                  title: d['gloss'] as String,
                  sub: d['meaning'] as String?,
                  onTap: () => Nav.push('/sign/${Uri.encodeComponent(d['id'] as String)}'),
                ),
            ],
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 30),
            child: T('Tap the heart on a dictionary entry to keep it here.', size: 14, color: AppColors.textMuted, textAlign: TextAlign.center),
          ),
      ],
    );
  }
}
