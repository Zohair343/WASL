import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../nav.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../ui/chrome.dart';
import '../ui/kit.dart';
import '../ui/lists.dart';

final _letters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ'.split('');

class DictionaryScreen extends StatefulWidget {
  const DictionaryScreen({super.key});
  @override
  State<DictionaryScreen> createState() => _DictionaryScreenState();
}

class _DictionaryScreenState extends State<DictionaryScreen> {
  final TextEditingController _q = TextEditingController();
  String cat = '';

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final lib = app.library;
    final cats = lib.categories();
    final q = _q.text;
    final list = (cat != 'alphabet' && cat != 'numbers') ? lib.search(q, cat.isEmpty ? null : cat) : [];
    final recent = app.store.recentSigns().take(10).toList();
    final fav = app.store.favSigns().toSet();
    final chips = <(String, String)>[('', 'All'), ...cats.entries.map((e) => (e.key, e.value)), ('alphabet', 'Alphabet'), ('numbers', 'Numbers')];
    return Screen(
      title: app.t('home.dictionary'),
      right: WBadge(label: app.language.short),
      navTab: 'home',
      children: [
        SearchField(controller: _q, onChanged: (_) => setState(() {}), placeholder: 'Search words or signs'),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            spacing: 8,
            children: [for (final c in chips) WChip(label: c.$2, active: cat == c.$1, onTap: () => setState(() => cat = c.$1))],
          ),
        ),
        if (q.isEmpty && cat.isEmpty && recent.isNotEmpty) ...[
          const SectionTitle('Recently viewed'),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              spacing: 8,
              children: [
                for (final id in recent) WChip(label: id.replaceFirst(RegExp(r'^(FS|NUM)-'), ''), onTap: () => Nav.push('/sign/${Uri.encodeComponent(id)}')),
              ],
            ),
          ),
        ],
        Notice(
          icon: LucideIcons.info,
          text: 'All entries are unverified demonstration animations authored from public descriptions. They have not been reviewed by Deaf signers.',
        ),
        if (cat == 'alphabet' || cat == 'numbers')
          Directionality(
            textDirection: TextDirection.ltr,
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final e in (cat == 'alphabet' ? _letters.map((c) => ('FS-$c', c)) : [for (var n = 0; n <= 10; n++) ('NUM-$n', '$n')]))
                    Pressable(
                      semanticsLabel: '${cat == 'alphabet' ? 'Letter' : 'Number'} ${e.$2}',
                      scale: 0.95,
                      onTap: () => Nav.push('/sign/${e.$1}'),
                      builder: (c, p) => Container(
                        width: 58,
                        height: 58,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: AppColors.glassFill,
                          borderRadius: BorderRadius.circular(Radii.md),
                          border: Border.all(color: AppColors.glassLine),
                        ),
                        child: T(e.$2, weight: 'bold', size: 20),
                      ),
                    ),
                ],
              ),
            ),
          )
        else if (list.isNotEmpty)
          Group(
            children: [
              for (final d in list)
                ListRow(
                  lead: (d['gloss'] as String)[0],
                  title: '${d['gloss']}${fav.contains(d['id']) ? '  ★' : ''}',
                  sub: '${((d['words'] as List?) ?? const []).take(4).join(', ')} · ${cats[d['category']] ?? d['category']}',
                  onTap: () => Nav.push('/sign/${Uri.encodeComponent(d['id'] as String)}'),
                ),
            ],
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 30),
            child: T(
              'No signs match “$q”. In the translator, unknown words are fingerspelled.',
              size: 14,
              color: AppColors.textMuted,
              textAlign: TextAlign.center,
            ),
          ),
      ],
    );
  }
}
