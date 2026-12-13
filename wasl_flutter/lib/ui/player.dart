// Playback controls bound to AARIZ's animator: play/pause, replay, progress, speed,
// and per-sign chips (tap to replay one sign; the playing sign glows).
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../avatar/controller.dart';
import '../engine/avatar/animator.dart';
import '../engine/avatar/timeline.dart';
import '../state/app_state.dart';
import '../theme.dart';
import 'kit.dart';

class PlaybackSnap {
  PlaybackSnap(this.hasTimeline, this.playing, this.duration, this.speed, this.segment, this.progress);
  final bool hasTimeline, playing;
  final double duration, speed, progress;
  final int segment;
}

/// Subscribes to the avatar's animator events (state, segment, time) and rebuilds with a snapshot.
class PlaybackBuilder extends StatefulWidget {
  const PlaybackBuilder({super.key, required this.builder});
  final Widget Function(BuildContext, PlaybackSnap) builder;
  @override
  State<PlaybackBuilder> createState() => _PlaybackBuilderState();
}

class _PlaybackBuilderState extends State<PlaybackBuilder> {
  AnimState? _st;
  int _segment = -1;
  double _progress = 0, _lastP = 0;
  void Function()? _off;

  @override
  void initState() {
    super.initState();
    _st = avatar.animator?.state();
    _off = avatar.on((evt, v) {
      if (!mounted) return;
      if (evt == 'state') _update(() => _st = v as AnimState);
      if (evt == 'segment') _update(() => _segment = v as int);
      if (evt == 'time') {
        final d = avatar.animator?.timeline?.duration ?? 1;
        final p = ((v as double) / d).clamp(0.0, 1.0).toDouble();
        if ((p - _lastP).abs() > 0.01 || p == 1) {
          _lastP = p;
          _update(() => _progress = p);
        }
      }
    });
  }

  /// Animator events may fire while the framework is building (e.g. settings applied by a stage): defer then.
  void _update(VoidCallback fn) {
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(fn);
      });
    } else {
      setState(fn);
    }
  }

  @override
  void dispose() {
    _off?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = _st;
    return widget.builder(context, PlaybackSnap(s?.hasTimeline ?? false, s?.playing ?? false, s?.duration ?? 0, s?.speed ?? 1, _segment, _progress));
  }
}

const speeds = [0.5, 0.75, 1.0, 1.25, 1.5];
String fmtSpeed(double s) => s == s.roundToDouble() ? s.toInt().toString() : s.toString();

class Playbar extends StatelessWidget {
  const Playbar({super.key});
  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final speed = app.settings.speed == 0 ? 1.0 : app.settings.speed;
    return PlaybackBuilder(
      builder: (context, pb) {
        return Semantics(
          container: true,
          label: 'Playback controls',
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              spacing: 8,
              children: [
                Opacity(
                  opacity: pb.hasTimeline ? 1 : 0.4,
                  child: Pressable(
                    semanticsLabel: pb.playing ? app.t('play.pause') : app.t('play.play'),
                    scale: 0.92,
                    disabled: !pb.hasTimeline,
                    onTap: () {
                      tap();
                      avatar.animator?.toggle();
                    },
                    builder: (c, p) => Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(colors: [const Color(0xFF3AA882), AppColors.primaryDeep]),
                      ),
                      child: Icon(pb.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 24, color: const Color(0xFFF3EDE1)),
                    ),
                  ),
                ),
                IconBtn(icon: LucideIcons.rotateCcw, label: app.t('play.replay'), disabled: !pb.hasTimeline, onTap: () => avatar.animator?.replay()),
                Expanded(
                  child: Container(
                    height: 4,
                    decoration: BoxDecoration(color: const Color.fromRGBO(243, 237, 225, 0.1), borderRadius: BorderRadius.circular(2)),
                    clipBehavior: Clip.antiAlias,
                    alignment: AlignmentDirectional.centerStart,
                    child: FractionallySizedBox(
                      widthFactor: pb.progress,
                      child: Container(
                        decoration: BoxDecoration(gradient: LinearGradient(colors: [AppColors.primary, AppColors.primaryText, AppColors.gold])),
                      ),
                    ),
                  ),
                ),
                Pressable(
                  semanticsLabel: '${app.t('play.speed')}: ${fmtSpeed(speed)}×',
                  scale: 0.95,
                  onTap: () {
                    tap();
                    final i = speeds.indexOf(speed);
                    final next = speeds[(i + 1) % speeds.length];
                    app.update({'speed': next});
                  },
                  builder: (c, p) => Container(
                    constraints: const BoxConstraints(minWidth: 56),
                    height: 40,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: const Color.fromRGBO(43, 138, 103, 0.18),
                      borderRadius: BorderRadius.circular(Radii.pill),
                      border: Border.all(color: const Color.fromRGBO(127, 211, 174, 0.2)),
                    ),
                    child: T('${fmtSpeed(speed)}×', weight: 'bold', size: 13, color: AppColors.primaryText),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// items: resolved translation items; onCaption(item|null) fires as signs play.
class SignChips extends StatefulWidget {
  const SignChips({super.key, required this.items, this.onCaption});
  final List<PlayItem> items;
  final ValueChanged<PlayItem?>? onCaption;
  @override
  State<SignChips> createState() => _SignChipsState();
}

class _SignChipsState extends State<SignChips> {
  int _lastPlaying = -2;
  @override
  Widget build(BuildContext context) {
    return PlaybackBuilder(
      builder: (context, pb) {
        final tl = avatar.animator?.timeline;
        final seg = (tl != null && pb.segment >= 0 && pb.segment < tl.segments.length) ? tl.segments[pb.segment] : null;
        final playingIndex = seg?.index ?? -1;
        if (playingIndex != _lastPlaying) {
          _lastPlaying = playingIndex;
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => widget.onCaption?.call(playingIndex >= 0 && playingIndex < widget.items.length ? widget.items[playingIndex] : null),
          );
        }
        return Semantics(
          label: 'Signs in this translation',
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              spacing: 6,
              children: [
                for (var i = 0; i < widget.items.length; i++)
                  WChip(
                    label: widget.items[i].label,
                    missing: widget.items[i].kind == 'missing',
                    spelled: widget.items[i].kind == 'letter',
                    playing: i == playingIndex,
                    onTap: widget.items[i].kind == 'missing'
                        ? null
                        : () {
                            final idx = avatar.animator?.timeline?.segments.indexWhere((s) => s.index == i) ?? -1;
                            if (idx >= 0) avatar.animator!.playSegment(idx);
                          },
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
