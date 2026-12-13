import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../avatar/avatar_stage.dart';
import '../avatar/controller.dart';
import '../brand.dart';
import '../engine/avatar/timeline.dart';
import '../lessons.dart';
import '../nav.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../ui/chrome.dart';
import '../ui/kit.dart';
import '../ui/lists.dart';
import '../ui/player.dart';

class LearnScreen extends StatelessWidget {
  const LearnScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final progress = app.store.progress();
    return Screen(
      title: '${app.t('home.learn')} ${app.language.short}',
      navTab: 'home',
      children: [
        Notice(
          icon: LucideIcons.info,
          text:
              'Practice material for the demo vocabulary. Animations are unverified — learn ${app.language.short} from Deaf teachers and community resources; use this as a supplement.',
        ),
        Pressable(
          semanticsLabel: 'Quick quiz',
          onTap: () {
            tap();
            Nav.push('/learn/quiz');
          },
          builder: (c, p) => Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Radii.lg),
              gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [const Color(0xFF35A07C), AppColors.primary]),
              boxShadow: shadow(10, AppColors.auraEmerald),
            ),
            child: Row(
              spacing: 14,
              children: [
                const Icon(LucideIcons.graduationCap, size: 30, color: Color(0xFFF3EDE1)),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      T('Quick quiz', weight: 'bold', size: 17, color: const Color(0xFFF3EDE1)),
                      T(
                        'Watch ${brand.avatarName} sign and pick the meaning. Best: ${app.store.quizBest()}/10',
                        size: 13,
                        color: const Color.fromRGBO(243, 237, 225, 0.85),
                      ),
                    ],
                  ),
                ),
                const Flip(child: Icon(LucideIcons.arrowRight, size: 20, color: Color(0xFFF3EDE1))),
              ],
            ),
          ),
        ),
        const SectionTitle('Lessons'),
        Group(
          children: [
            for (final l in lessons)
              Builder(
                builder: (context) {
                  final avail = l.items.where((i) => RegExp(r'^(FS|NUM)-').hasMatch(i) || app.library.get(i) != null).toList();
                  final done = (progress[l.id] ?? const []).where(avail.contains).length;
                  return ListRow(
                    icon: l.icon,
                    title: l.title,
                    sub: '${l.desc} · $done/${avail.length} practised',
                    progress: avail.isNotEmpty ? done / avail.length : 0,
                    onTap: () => Nav.push('/learn/${l.id}'),
                  );
                },
              ),
          ],
        ),
      ],
    );
  }
}

String _label(String id) => id.replaceFirst(RegExp(r'^(FS|NUM)-'), '');
List<T> _shuffle<T>(List<T> a) => List<T>.of(a)..shuffle(math.Random());

class LessonRoute extends StatelessWidget {
  const LessonRoute({super.key, required this.id});
  final String id;
  @override
  Widget build(BuildContext context) => id == 'quiz' ? const _Quiz() : _Lesson(id: id);
}

class _Lesson extends StatefulWidget {
  const _Lesson({required this.id});
  final String id;
  @override
  State<_Lesson> createState() => _LessonState();
}

class _LessonState extends State<_Lesson> {
  String? active;

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final lesson = lessons.where((l) => l.id == widget.id).firstOrNull;
    if (lesson == null) return const Screen(title: 'Lesson', back: true, navTab: 'home', children: []);
    final height = MediaQuery.sizeOf(context).height;
    final items = lesson.items.where((i) => lookupSign(app.library, i) != null).toList();
    final done = (app.store.progress()[widget.id] ?? const []).toSet();
    final activeDef = active != null ? lookupSign(app.library, active!) : null;
    void play(String i) {
      final def = lookupSign(app.library, i)!;
      avatar.play([PlayItem(kind: def['kind'] == 'letter' ? 'letter' : 'sign', def: def, label: def['gloss'] as String)]);
      app.store.markLearned(widget.id, i);
      setState(() => active = i);
    }

    return Screen(
      title: lesson.title,
      back: true,
      navTab: 'home',
      children: [
        AvatarStage(framing: 'upper', height: (height * 0.42).clamp(0.0, 380.0).toDouble()),
        const Playbar(),
        T(
          activeDef != null ? '${activeDef['gloss']} — ${activeDef['meaning'] ?? ''}' : 'Tap an item to watch it signed.',
          size: 14,
          color: AppColors.textMuted,
        ),
        Directionality(
          textDirection: Directionality.of(context),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final i in items)
                Pressable(
                  semanticsLabel: '${_label(i)}${done.contains(i) ? ', practised' : ''}',
                  scale: 0.95,
                  onTap: () {
                    tap();
                    play(i);
                  },
                  builder: (c, p) => Container(
                    width: 58,
                    height: 58,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: active == i ? AppColors.primary : AppColors.glassFill,
                      borderRadius: BorderRadius.circular(Radii.md),
                      border: Border.all(color: active == i ? Colors.transparent : AppColors.glassLine),
                    ),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        T(_label(i), weight: 'bold', size: _label(i).length > 3 ? 11 : 18, color: active == i ? AppColors.onPrimary : AppColors.text),
                        if (done.contains(i))
                          Positioned(
                            top: -22,
                            right: -22,
                            child: Container(
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(shape: BoxShape.circle, color: AppColors.success),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        GhostButton(
          icon: LucideIcons.play,
          tone: 'green',
          label: 'Play all in order',
          onTap: () => avatar.play(
            items.map((i) {
              final def = lookupSign(app.library, i)!;
              return PlayItem(kind: widget.id == 'alphabet' ? 'letter' : 'sign', def: def, label: def['gloss'] as String);
            }).toList(),
          ),
        ),
      ],
    );
  }
}

class _Quiz extends StatefulWidget {
  const _Quiz();
  @override
  State<_Quiz> createState() => _QuizState();
}

class _QuizState extends State<_Quiz> {
  late List<SignDef> pool;
  late int rounds;
  late List<SignDef> order;
  int round = 0, score = 0;
  String? picked;
  bool ready = false;
  List<SignDef> choices = [];
  bool _init = false;
  bool _best = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_init) return;
    _init = true;
    pool = AppScope.read(context).library.all();
    rounds = math.min(10, pool.length);
    order = _shuffle(pool).take(rounds).toList();
    _makeChoices();
  }

  void _makeChoices() {
    if (round >= order.length) return;
    final a = order[round];
    choices = _shuffle([a, ..._shuffle(pool.where((d) => d['id'] != a['id']).toList()).take(3)]);
  }

  void _playAnswer() {
    if (ready && round < order.length) avatar.play([PlayItem(kind: 'sign', def: order[round], label: '?')]);
  }

  void _pick(SignDef d) {
    if (picked != null) return;
    setState(() => picked = d['id'] as String);
    if (d['id'] == order[round]['id']) score++;
    Future<void>.delayed(const Duration(milliseconds: 1300), () {
      if (!mounted) return;
      setState(() {
        picked = null;
        round++;
        _makeChoices();
      });
      if (round >= rounds) {
        if (!_best) {
          _best = true;
          AppScope.read(context).store.setQuizBest(score);
        }
      } else {
        _playAnswer();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height;
    final finished = round >= rounds;
    final answer = finished ? null : order[round];
    return Screen(
      title: 'Quick quiz',
      back: true,
      navTab: 'home',
      right: WBadge(tone: 'ok', label: '$score pts'),
      children: [
        AvatarStage(
          framing: 'upper',
          tools: false,
          height: (height * 0.42).clamp(0.0, 380.0).toDouble(),
          onReady: () {
            ready = true;
            _playAnswer();
          },
        ),
        if (finished)
          Column(
            spacing: 14,
            children: [
              T('You scored $score / $rounds', weight: 'bold', size: 20),
              PrimaryButton(
                label: 'Play again',
                icon: LucideIcons.rotateCcw,
                onTap: () => setState(() {
                  order = _shuffle(pool).take(rounds).toList();
                  round = 0;
                  score = 0;
                  _best = false;
                  _makeChoices();
                  _playAnswer();
                }),
              ),
            ],
          )
        else ...[
          Row(
            spacing: 10,
            children: [
              GhostButton(icon: LucideIcons.rotateCcw, tone: 'green', label: 'Watch again', onTap: _playAnswer),
              Flexible(child: T('Question ${round + 1} of $rounds', size: 13, color: AppColors.textMuted)),
            ],
          ),
          T('What does ${brand.avatarName} sign?', weight: 'bold', size: 16),
          LayoutBuilder(
            builder: (context, c) {
              final w = (c.maxWidth - 8) / 2;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final ch in choices)
                    Builder(
                      builder: (context) {
                        final state = picked != null
                            ? (ch['id'] == answer!['id']
                                  ? 'ok'
                                  : ch['id'] == picked
                                  ? 'bad'
                                  : null)
                            : null;
                        return SizedBox(
                          width: w,
                          child: Pressable(
                            semanticsLabel: ch['gloss'] as String,
                            scale: 0.97,
                            onTap: () {
                              tap();
                              _pick(ch);
                            },
                            builder: (c, p) => Container(
                              constraints: const BoxConstraints(minHeight: 56),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: state == 'ok'
                                    ? AppColors.primary
                                    : state == 'bad'
                                    ? AppColors.rust
                                    : AppColors.glassFill,
                                borderRadius: BorderRadius.circular(Radii.md),
                                border: Border.all(color: AppColors.glassLineStrong),
                              ),
                              child: T(ch['gloss'] as String, weight: 'bold', size: 15),
                            ),
                          ),
                        );
                      },
                    ),
                ],
              );
            },
          ),
          if (picked != null)
            Semantics(
              liveRegion: true,
              child: T(
                picked == answer!['id'] ? 'Correct!' : 'Not quite — that was ${answer['gloss']}.',
                weight: 'bold',
                size: 14,
                color: picked == answer['id'] ? AppColors.primaryText : AppColors.accentText,
              ),
            ),
        ],
      ],
    );
  }
}
