// ASL manual alphabet and numbers 0-10 expressed in the WASL sign format.
// Letters are performed in the fingerspelling space beside the dominant
// shoulder. Status: UNVERIFIED demonstration data.
import '../avatar/timeline.dart';

Map<String, dynamic> _l(String hs, [Map<String, dynamic> extra = const {}]) => {'loc': 'fs', 'palm': 'fwd', 'fing': 'up', 'hs': hs, ...extra};

Map<String, dynamic> _k(Map<String, dynamic> r) => {'R': r};

final Map<String, List<Map<String, dynamic>>> _letterKeys = {
  'A': [_k(_l('A'))],
  'B': [_k(_l('B'))],
  'C': [
    _k(_l('C', {'palm': 'in-fwd'})),
  ],
  'D': [
    _k(_l('D', {'palm': 'fwd-in'})),
  ],
  'E': [_k(_l('E'))],
  'F': [
    _k(_l('F', {'palm': 'fwd-in'})),
  ],
  'G': [
    _k(_l('G', {'palm': 'back', 'fing': 'in'})),
  ],
  'H': [
    _k(_l('H', {'palm': 'back', 'fing': 'in'})),
  ],
  'I': [_k(_l('I'))],
  'J': [
    _k(
      _l('I', {
        'off': [0, 0.03, 0],
      }),
    ),
    {
      'd': 200,
      'R': {
        'off': [0.01, -0.03, 0],
        'ease': 'linear',
      },
    },
    {
      'd': 200,
      'R': {
        'off': [-0.04, -0.04, 0],
        'palm': 'back-in',
      },
    },
  ],
  'K': [
    _k(_l('K', {'palm': 'in-fwd'})),
  ],
  'L': [_k(_l('L'))],
  'M': [
    _k(_l('M', {'palm': 'fwd-down', 'fing': 'up-fwd'})),
  ],
  'N': [
    _k(_l('N', {'palm': 'fwd-down', 'fing': 'up-fwd'})),
  ],
  'O': [
    _k(_l('O', {'palm': 'in-fwd'})),
  ],
  'P': [
    _k(
      _l('K', {
        'palm': 'down-in',
        'fing': 'fwd-down',
        'off': [0, -0.02, 0],
      }),
    ),
  ],
  'Q': [
    _k(
      _l('G', {
        'palm': 'back-in',
        'fing': 'down',
        'off': [0, -0.02, 0],
      }),
    ),
  ],
  'R': [_k(_l('R'))],
  'S': [_k(_l('S'))],
  'T': [_k(_l('T'))],
  'U': [_k(_l('H'))],
  'V': [_k(_l('V'))],
  'W': [_k(_l('W'))],
  'X': [
    _k(_l('X', {'palm': 'in-fwd'})),
  ],
  'Y': [_k(_l('Y'))],
  'Z': [
    _k(
      _l('1', {
        'fing': 'up-fwd',
        'off': [-0.03, 0.03, 0],
      }),
    ),
    {
      'd': 160,
      'R': {
        'off': [0.03, 0.03, 0],
        'ease': 'linear',
      },
    },
    {
      'd': 180,
      'R': {
        'off': [-0.03, -0.02, 0],
        'ease': 'linear',
      },
    },
    {
      'd': 160,
      'R': {
        'off': [0.03, -0.02, 0],
      },
    },
  ],
};

Map<String, dynamic> _n(String hs, String palm) => {'loc': 'fs', 'fing': 'up', 'hs': hs, 'palm': palm};

final Map<int, List<Map<String, dynamic>>> _numberKeys = {
  0: [_k(_n('O', 'in-fwd'))],
  1: [_k(_n('1', 'back'))],
  2: [_k(_n('V', 'back'))],
  3: [_k(_n('3', 'back'))],
  4: [_k(_n('4', 'back'))],
  5: [_k(_n('5', 'back'))],
  6: [_k(_n('W', 'fwd'))],
  7: [_k(_n('7', 'fwd'))],
  8: [_k(_n('8', 'fwd'))],
  9: [_k(_n('F', 'fwd'))],
  10: [
    _k(_n('10', 'in')),
    {
      'd': 130,
      'R': {'fing': 'up-in'},
    },
    {
      'd': 130,
      'R': {'fing': 'up-out'},
    },
    {
      'd': 130,
      'R': {'fing': 'up'},
    },
  ],
};

SignDef? letterDef(String ch) {
  final c = ch.toUpperCase();
  final keys = _letterKeys[c];
  if (keys == null) return null;
  return {
    'id': 'FS-$c',
    'gloss': c,
    'kind': 'letter',
    'category': 'alphabet',
    'words': <String>[],
    'status': 'demo-unverified',
    'meaning': 'The letter $c of the ASL manual alphabet.',
    'keys': keys,
  };
}

SignDef? numberDef(int n) {
  final keys = _numberKeys[n];
  if (keys == null) return null;
  return {
    'id': 'NUM-$n',
    'gloss': '$n',
    'kind': 'number',
    'category': 'numbers',
    'words': ['$n'],
    'status': 'demo-unverified',
    'meaning': 'The number $n.',
    'keys': keys,
  };
}

final List<String> alphabet = _letterKeys.keys.toList();
final List<int> numbers = _numberKeys.keys.toList();
