import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../brand.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../ui/chrome.dart';
import '../ui/kit.dart';
import '../ui/lists.dart';

const _status = [
  (
    '3D avatar AARIZ (skeleton, articulated fingers, face, IK arms, 180° entrance)',
    'Working',
    'Skinned character model (Aariz_2.glb) with a retargeted IK/handshape animation engine, rendered by a built-in software 3D renderer (Flutter).',
  ),
  (
    'Text → Sign animation engine',
    'Working',
    'Data-driven signs: handshape, location, orientation, movement, contact, facial signals; playback, speed, per-sign replay.',
  ),
  (
    'Sign vocabulary',
    'Demo · ASL, unverified',
    'About 50 demonstration signs. The PSL sign pack has not been added yet and must be verified by Deaf PSL signers.',
  ),
  ('Text → Sign translation', 'Demo only', 'Rule-based word-by-word gloss. Not grammatical sign language.'),
  (
    'Sign → Text (camera)',
    'Camera working · recognition simulated',
    'Live preview, capture states, check-and-correct, read aloud. Results are sample phrases until a PSL recognition model is connected.',
  ),
  ('Read-aloud', 'Working', 'Device text-to-speech.'),
  ('Voice input', 'Working where the device provides speech recognition', 'Uses the phone’s speech recognition service; explains when it is unavailable.'),
  ('English / Urdu interface', 'Working', 'Right-to-left layout and Nastaliq typography. Urdu text should be proof-read by a native speaker.'),
  ('Dictionary, saved phrases, history, lessons, quiz', 'Working', 'Stored on the device only.'),
];

class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final app = context.app;
    return Screen(
      title: app.t('set.about'),
      back: true,
      navTab: 'settings',
      children: [
        Glass(
          padding: const EdgeInsets.all(20),
          child: Column(
            spacing: 8,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(color: AppColors.cream, borderRadius: BorderRadius.circular(16)),
                child: Image.asset('assets/brand/wasl-logo.webp', width: 240, height: 83, fit: BoxFit.contain),
              ),
              Text(
                brand.appNameUrdu,
                style: TextStyle(
                  fontFamily: Fonts.urdu,
                  fontWeight: FontWeight.w700,
                  fontSize: 30,
                  height: 64 / 30,
                  color: AppColors.primaryText,
                  leadingDistribution: TextLeadingDistribution.even,
                ),
              ),
              T(brand.tagline, size: 13, color: AppColors.textMuted, textAlign: TextAlign.center),
              const WBadge(label: '1.0.0 · Flutter'),
            ],
          ),
        ),
        Glass(
          padding: const EdgeInsets.all(16),
          child: Row(
            spacing: 14,
            children: [
              Image.asset('assets/brand/ned-logo.webp', width: 54, height: 54),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    T(brand.project, weight: 'bold', size: 14),
                    T(brand.institution, size: 12.5, color: AppColors.textMuted),
                  ],
                ),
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
              const SectionTitle('Project team'),
              LayoutBuilder(
                builder: (context, c) {
                  final w = (c.maxWidth - 8) * 0.485;
                  return Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final n in brand.team)
                        Container(
                          width: w,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: AppColors.glassFill,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: AppColors.hairline),
                          ),
                          child: T(n, weight: 'semibold', size: 13),
                        ),
                    ],
                  );
                },
              ),
              T(
                '',
                size: 13,
                color: AppColors.textMuted,
                spans: [
                  tspan('Supervisor: ', size: 13, color: AppColors.textMuted),
                  tspan(brand.supervisor, weight: 'bold', size: 13),
                ],
              ),
            ],
          ),
        ),
        Notice(
          icon: LucideIcons.triangleAlert,
          text: 'This is a research prototype. It does not replace qualified PSL interpreters, especially in medical, legal or emergency situations.',
        ),
        const SectionTitle('Feature status'),
        Glass(
          padding: const EdgeInsets.all(4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < _status.length; i++)
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: i == 0 ? Colors.transparent : AppColors.hairline)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 3,
                    children: [
                      T(_status[i].$1, weight: 'semibold', size: 13.5),
                      T(_status[i].$2, weight: 'bold', size: 12.5, color: AppColors.gold),
                      T(_status[i].$3, size: 12.5, color: AppColors.textMuted),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SectionTitle('Privacy'),
        Glass(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              T(
                '',
                size: 13,
                spans: [
                  tspan('No account, no analytics, no ads.', weight: 'bold', size: 13),
                  tspan(' History and saved phrases stay on this device.', size: 13),
                ],
              ),
              T(
                '',
                size: 13,
                spans: [
                  tspan('Camera:', weight: 'bold', size: 13),
                  tspan(' used only while the Sign → Text screen is open. Video is not recorded or uploaded.', size: 13),
                ],
              ),
              T(
                '',
                size: 13,
                spans: [
                  tspan('Speech:', weight: 'bold', size: 13),
                  tspan(
                    " recognition and read-aloud use your phone's speech services, which may process audio on the device or on the provider's servers.",
                    size: 13,
                  ),
                ],
              ),
              T(
                '',
                size: 13,
                spans: [
                  tspan('Translation:', weight: 'bold', size: 13),
                  tspan(' demo mode runs on the device. Text is only sent elsewhere if you connect a translation service in Settings.', size: 13),
                ],
              ),
            ],
          ),
        ),
        const SectionTitle('Open-source licences'),
        Glass(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 4,
            children: [
              for (final l in const [
                'Flutter, Dart — BSD-3-Clause',
                'Flutter packages (camera, shared_preferences, flutter_tts, speech_to_text, share_plus, permission_handler, http, vector_math) — see each package licence',
                'Lucide icons — ISC',
                'Plus Jakarta Sans, Noto Nastaliq Urdu — SIL Open Font License 1.1',
                'WASL logo and artwork © the WASL project team. AARIZ character model supplied by the project; sign data: original work.',
              ])
                T(l, size: 12.5, color: AppColors.textMuted),
            ],
          ),
        ),
      ],
    );
  }
}
