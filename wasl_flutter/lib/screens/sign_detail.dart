import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../avatar/avatar_stage.dart';
import '../avatar/controller.dart';
import '../engine/avatar/timeline.dart';
import '../lessons.dart';
import '../nav.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../ui/chrome.dart';
import '../ui/kit.dart';
import '../ui/player.dart';

class SignDetailScreen extends StatefulWidget {
  const SignDetailScreen({super.key, required this.id});
  final String id;
  @override
  State<SignDetailScreen> createState() => _SignDetailScreenState();
}

class _SignDetailScreenState extends State<SignDetailScreen> {
  bool _fav = false, _ready = false, _played = false;
  SignDef? def;

  @override
  void initState() {
    super.initState();
    final app = AppScope.read(context);
    def = lookupSign(app.library, widget.id);
    _fav = app.store.favSigns().contains(widget.id);
    if (def != null) WidgetsBinding.instance.addPostFrameCallback((_) => app.store.addRecentSign(def!['id'] as String));
  }

  void _maybePlay() {
    if (_ready && def != null && !_played) {
      _played = true;
      avatar.play([PlayItem(kind: def!['kind'] == 'letter' ? 'letter' : 'sign', def: def, label: def!['gloss'] as String)]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final d = def;
    if (d == null) {
      return Screen(
        title: 'Sign not found',
        back: true,
        navTab: 'home',
        children: [T('“${widget.id}” is not in the installed vocabulary.', color: AppColors.textMuted)],
      );
    }
    final height = MediaQuery.sizeOf(context).height;
    final cats = app.library.categories();
    final related = ((d['related'] as List?) ?? const []).cast<String>().where((r) => app.library.get(r) != null).toList();
    final align = app.isRTL ? TextAlign.right : TextAlign.left;
    Widget section(String title, String? body) => (body == null || body.isEmpty)
        ? const SizedBox.shrink()
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 4,
            children: [
              T(title.toUpperCase(), weight: 'bold', size: 11.5, color: AppColors.textFaint, style: const TextStyle(letterSpacing: 1.2), textAlign: align),
              T(body, size: 15, textAlign: align),
            ],
          );
    final sections = <(String, String?)>[
      ('Meaning', d['meaning'] as String?),
      ('English words', ((d['words'] as List?) ?? const []).join(', ')),
      ('How it is signed', d['description'] as String?),
      ('Example (gloss)', d['example'] as String?),
    ].where((s) => s.$2 != null && s.$2!.isNotEmpty).toList();
    return Screen(
      title: d['gloss'] as String,
      back: true,
      navTab: 'home',
      right: IconBtn(
        icon: LucideIcons.heart,
        label: _fav ? 'Remove from favourite signs' : 'Add to favourite signs',
        active: _fav,
        onTap: () {
          final on = app.store.toggleFavSign(d['id'] as String);
          setState(() => _fav = on);
          app.toast(on ? 'Added to favourite signs' : 'Removed from favourite signs');
        },
      ),
      children: [
        AvatarStage(
          framing: 'upper',
          height: (height * 0.44).clamp(0.0, 400.0).toDouble(),
          label: 'AARIZ signing ${d['gloss']}',
          onReady: () {
            _ready = true;
            _maybePlay();
          },
        ),
        const Playbar(),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            WBadge(tone: 'demo', icon: LucideIcons.info, label: 'Unverified demo animation'),
            WBadge(label: cats[d['category']] ?? (d['category'] as String? ?? '')),
          ],
        ),
        Glass(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 14, children: [for (final s in sections) section(s.$1, s.$2)]),
        ),
        if (d['notes'] != null) Notice(tone: 'info', icon: LucideIcons.info, text: d['notes'] as String),
        if (related.isNotEmpty)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              T('RELATED SIGNS', weight: 'bold', size: 11.5, color: AppColors.textFaint, style: const TextStyle(letterSpacing: 1.2), textAlign: align),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [for (final r in related) WChip(label: r, onTap: () => Nav.push('/sign/${Uri.encodeComponent(r)}'))],
              ),
            ],
          ),
        if (d['kind'] != 'letter' && d['kind'] != 'number')
          GhostButton(
            icon: LucideIcons.languages,
            tone: 'green',
            label: 'Use in translator',
            onTap: () => Nav.goTab('translate', text: (((d['words'] as List?) ?? [d['gloss']]).first) as String),
          ),
      ],
    );
  }
}
