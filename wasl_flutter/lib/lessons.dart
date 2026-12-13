import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'engine/avatar/timeline.dart';
import 'engine/signs/fingerspelling.dart';
import 'engine/signs/sign_library.dart';

class Lesson {
  const Lesson(this.id, this.title, this.desc, this.icon, this.items);
  final String id, title, desc;
  final IconData icon;
  final List<String> items;
}

final List<Lesson> lessons = [
  Lesson('alphabet', 'Manual alphabet', 'Fingerspell A to Z', LucideIcons.hand, 'ABCDEFGHIJKLMNOPQRSTUVWXYZ'.split('').map((c) => 'FS-$c').toList()),
  Lesson('numbers', 'Numbers 0–10', 'Count on one hand', LucideIcons.list, [for (var n = 0; n <= 10; n++) 'NUM-$n']),
  const Lesson('greetings', 'Greetings & courtesy', 'Hello, thank you, please…', LucideIcons.sparkles, [
    'HELLO',
    'GOODBYE',
    'THANK-YOU',
    'PLEASE',
    'SORRY',
    'NICE',
    'MEET',
  ]),
  const Lesson('people', 'People & pronouns', 'Me, you, family…', LucideIcons.userRound, [
    'ME',
    'YOU',
    'MY',
    'YOUR',
    'NAME',
    'MOTHER',
    'FATHER',
    'FAMILY',
    'DEAF',
    'HEARING',
  ]),
  const Lesson('everyday', 'Everyday needs', 'Help, want, eat, drink…', LucideIcons.heart, [
    'YES',
    'NO',
    'HELP',
    'WANT',
    'NEED',
    'EAT',
    'DRINK',
    'WATER',
    'MORE',
    'BATHROOM',
    'STOP',
    'WAIT',
  ]),
  const Lesson('questions', 'Questions & time', 'What, where, how, tomorrow…', LucideIcons.circleQuestionMark, [
    'WHAT',
    'WHERE',
    'HOW',
    'NOW',
    'TOMORROW',
    'YESTERDAY',
    'MORNING',
    'NIGHT',
  ]),
];

/// Dictionary ids: 'FS-A' letters, 'NUM-3' numbers, otherwise a sign pack id.
SignDef? lookupSign(SignLibrary? library, String id) {
  if (RegExp(r'^FS-[A-Z]$').hasMatch(id)) return letterDef(id.substring(3));
  if (RegExp(r'^NUM-\d+$').hasMatch(id)) return numberDef(int.parse(id.substring(4)));
  return library?.get(id);
}

String timeAgo(int ts) {
  final s = ((DateTime.now().millisecondsSinceEpoch - ts) / 1000).round();
  if (s < 60) return 'just now';
  if (s < 3600) return '${(s / 60).round()} min ago';
  if (s < 86400) return '${(s / 3600).round()} h ago';
  final d = DateTime.fromMillisecondsSinceEpoch(ts);
  return '${d.month}/${d.day}/${d.year}';
}
