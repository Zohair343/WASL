import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../avatar/avatar_stage.dart';
import '../avatar/controller.dart';
import '../brand.dart';
import '../engine/avatar/timeline.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../ui/chrome.dart';
import '../ui/kit.dart';
import '../ui/lists.dart';

const _skin = ['#f1c7a9', '#e0a983', '#c98e6b', '#a8704f', '#7d4f36', '#5a3826'];
const _shirt = ['#0E5A45', '#2B8A67', '#9B3F2B', '#2A2A22', '#1f3b4d'];
const _hair = ['#1f1612', '#0f0f12', '#6b4a2f', '#b5893d', '#8c8c8c'];

Color _c(String hex) => Color(0xFF000000 | int.parse(hex.substring(1), radix: 16));

class AvatarSettingsScreen extends StatelessWidget {
  const AvatarSettingsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final s = app.settings;
    final height = MediaQuery.sizeOf(context).height;
    Widget swatches(String key, List<String> list, String label) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        T(label, weight: 'bold', size: 14),
        Semantics(
          label: label,
          child: Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (var i = 0; i < list.length; i++)
                Semantics(
                  button: true,
                  selected: s.avatar[key] == list[i],
                  label: '$label option ${i + 1}',
                  child: GestureDetector(
                    onTap: () {
                      tap();
                      app.update({
                        'avatar': {...s.avatar, key: list[i]},
                      });
                    },
                    child: Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _c(list[i]),
                        border: Border.all(color: s.avatar[key] == list[i] ? AppColors.primaryText : AppColors.background, width: 3),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
    return Screen(
      title: app.t('set.avatar'),
      back: true,
      navTab: 'settings',
      children: [
        AvatarStage(framing: s.framing, height: (height * 0.42).clamp(0.0, 380.0).toDouble(), label: '${brand.avatarName} preview'),
        GhostButton(
          icon: LucideIcons.play,
          tone: 'green',
          label: 'Preview signing',
          onTap: () => avatar.play(
            ['HELLO', 'NICE', 'MEET', 'YOU']
                .map((id) => app.library.get(id))
                .whereType<Map<String, dynamic>>()
                .map((def) => PlayItem(kind: 'sign', def: def, label: def['gloss'] as String))
                .toList(),
          ),
        ),
        swatches('skin', _skin, 'Skin tone'),
        if (avatar.model == null) swatches('shirt', _shirt, 'Top colour'),
        swatches('hair', _hair, 'Hair colour'),
        T(
          avatar.model == null
              ? 'Tops are kept dark and plain so the hands contrast clearly, as interpreters do.'
              : 'The outfit comes with the character model; skin tone and hair colour tint its textures.',
          size: 12.5,
          color: AppColors.textMuted,
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            T('Default camera', weight: 'bold', size: 14),
            Segmented<String>(
              value: s.framing,
              onChange: (v) => app.update({'framing': v}),
              label: 'Default camera framing',
              options: const [('upper', 'Upper body', null), ('close', 'Close-up', null), ('full', 'Full body', null)],
            ),
          ],
        ),
        T('Tip: drag on ${brand.avatarName} to rotate, pinch to zoom. The reset button restores this framing.', size: 12.5, color: AppColors.textMuted),
      ],
    );
  }
}
