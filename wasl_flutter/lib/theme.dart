// WASL design tokens (dark theme, as in the original app). Colours come from the
// original brand.json plus the aura palette.
import 'package:material_ui/material_ui.dart';

Color _h(String hex, [double opacity = 1]) {
  final v = int.parse(hex.replaceFirst('#', ''), radix: 16);
  return Color(0xFF000000 | v).withValues(alpha: opacity);
}

class AppColors {
  AppColors._();
  static final primary = _h('#2B8A67');
  static final primaryDeep = _h('#0E5A45');
  static final primaryText = _h('#7FD3AE');
  static final onPrimary = _h('#F3EDE1');
  static final primarySoft = _h('#1C3A2E');
  static final secondary = _h('#2B8A67');
  static final accent = _h('#C8553D');
  static final accentText = _h('#E8957F');
  static final rust = _h('#9B3F2B');
  static final ochre = _h('#C98F2B');
  static final gold = _h('#E3B04B');
  static final cream = _h('#FBF3E3');
  static final background = _h('#181C19');
  static final backgroundDeep = _h('#121513');
  static final surface = _h('#222A25');
  static final surfaceAlt = _h('#2B342D');
  static final mint = _h('#1C3A2E');
  static final border = _h('#36423A');
  static final borderAlt = _h('#2E3832');
  static final text = _h('#F3EDE1');
  static final textMuted = _h('#B9B6AA');
  static final textFaint = _h('#8C8A80');
  static final avatarBgTop = _h('#1A2A23');
  static final avatarBgBottom = _h('#141815');
  static final success = _h('#7FD3AE');
  static final warning = _h('#E3B04B');
  static final warningBg = _h('#33291A');
  static final danger = _h('#E8957F');
  static final dangerBg = _h('#3A211B');

  // aura (luminous background palette)
  static final auraEmerald = _h('#22C08B');
  static final auraTeal = _h('#38C9C2');
  static final auraLilac = _h('#A98BFA');
  static final auraPeach = _h('#F4A57F');
  static final auraGold = _h('#E8B84A');

  // glass
  static const glassFill = Color.fromRGBO(255, 255, 255, 0.07);
  static const glassFillStrong = Color.fromRGBO(255, 255, 255, 0.11);
  static const glassBase = Color.fromRGBO(18, 21, 19, 0.42);
  static const glassBaseStrong = Color.fromRGBO(18, 21, 19, 0.58);
  static const glassLine = Color.fromRGBO(255, 255, 255, 0.15);
  static const glassLineStrong = Color.fromRGBO(255, 255, 255, 0.24);
  static const hairline = Color.fromRGBO(243, 237, 225, 0.09);
  static final charcoal = _h('#1D211F');
  static const scrim = Color.fromRGBO(8, 10, 9, 0.62);
}

/// Diagonal sheen laid over every glass surface (white .14 -> .04 -> .07).
const glassSheen = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [Color.fromRGBO(255, 255, 255, 0.14), Color.fromRGBO(255, 255, 255, 0.04), Color.fromRGBO(255, 255, 255, 0.07)],
  stops: [0, 0.55, 1],
);

/// WASL logo palette (green -> ochre -> terracotta), reading order right -> left in Urdu.
final logoGradient = [_h('#C3653E'), _h('#C7824C'), _h('#40865C'), _h('#105F47')];

/// Signer / Non-Signer buttons: mint/aqua -> peach -> pink -> lavender.
final pastelColors = [
  for (final c in ['#A5D7CB', '#BECDBA', '#DCBEA1', '#EEAF93', '#E2ACB3', '#D7B5DB', '#CEB6F1', '#CBB2F3']) _h(c),
];
const pastelStops = [0.0, 0.15, 0.3, 0.45, 0.6, 0.75, 0.9, 1.0];

class Fonts {
  Fonts._();
  static const sans = 'PlusJakartaSans';
  static const urdu = 'NotoNastaliqUrdu';
}

class Radii {
  Radii._();
  static const sm = 10.0, md = 14.0, lg = 26.0, xl = 30.0, pill = 999.0;
}

/// RN-style drop shadow for a given "elevation" (shadowOpacity .35, radius 1.6x, offset y/2).
List<BoxShadow> shadow([double elevation = 8, Color color = Colors.black]) => [
  BoxShadow(color: color.withValues(alpha: 0.35), blurRadius: elevation * 1.6, offset: Offset(0, elevation / 2)),
];

FontWeight weightOf(String w) => switch (w) {
  'medium' => FontWeight.w500,
  'semibold' => FontWeight.w600,
  'bold' => FontWeight.w700,
  'extrabold' => FontWeight.w800,
  _ => FontWeight.w400,
};

/// Typography helper: picks the Nastaliq face for Urdu text and adds its taller line height.
TextStyle typeStyle(double size, String weight, {bool urdu = false, Color? color}) {
  if (urdu) {
    final bold = weight == 'bold' || weight == 'extrabold';
    final fs = size * 0.95;
    return TextStyle(
      fontFamily: Fonts.urdu,
      fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
      fontSize: fs,
      height: (size * 2.05) / fs,
      color: color,
      leadingDistribution: TextLeadingDistribution.even,
    );
  }
  return TextStyle(
    fontFamily: Fonts.sans,
    fontWeight: weightOf(weight),
    fontSize: size,
    height: (size * 1.42).roundToDouble() / size,
    color: color,
    leadingDistribution: TextLeadingDistribution.even,
  );
}
