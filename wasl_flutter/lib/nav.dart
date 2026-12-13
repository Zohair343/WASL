// Navigation (equivalent of the Expo Router structure):
//   /welcome                      AARIZ's entrance + Signer / Non-Signer
//   /tabs  (home|camera|translate|settings)   tab shell with the floating nav
//   /dictionary /learn /learn/:id /saved /history /about /languages /avatar /service /sign/:id
// All stack transitions are fades, as in the original.
import 'package:material_ui/material_ui.dart';

class Nav {
  static final GlobalKey<NavigatorState> key = GlobalKey<NavigatorState>();
  static const tabNames = ['home', 'camera', 'translate', 'settings'];
  static final ValueNotifier<int> tab = ValueNotifier(0);

  /// Text handed to the Translate tab (route param `text`), consumed once.
  static final ValueNotifier<String?> translateText = ValueNotifier(null);

  static NavigatorState get _nav => key.currentState!;

  static PageRoute<T> route<T>(Widget Function(BuildContext) builder, {String? name, Object? arguments}) => PageRouteBuilder<T>(
    settings: RouteSettings(name: name, arguments: arguments),
    transitionDuration: const Duration(milliseconds: 220),
    reverseTransitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (c, a, s) => builder(c),
    transitionsBuilder: (c, a, s, child) => FadeTransition(
      opacity: CurvedAnimation(parent: a, curve: Curves.easeOut),
      child: child,
    ),
  );

  static Future<T?> push<T>(String path) => _nav.pushNamed<T>(path);

  /// router.navigate('/home' | '/camera' | ...): switch tab, closing any screens above the tabs.
  static void goTab(String name, {String? text}) {
    final i = tabNames.indexOf(name);
    if (i < 0) return;
    if (text != null) translateText.value = text;
    tab.value = i;
    var found = false;
    _nav.popUntil((r) {
      if (r.settings.name == '/tabs') {
        found = true;
        return true;
      }
      return r.isFirst;
    });
    if (!found) _nav.pushNamedAndRemoveUntil('/tabs', (r) => false);
  }

  /// router.replace('/camera' | '/translate' | '/home') from the welcome screen: tabs replace everything.
  static void replaceAllWithTab(String name) {
    final i = tabNames.indexOf(name);
    if (i >= 0) tab.value = i;
    _nav.pushNamedAndRemoveUntil('/tabs', (r) => false);
  }

  static void back(BuildContext context) {
    final nav = Navigator.of(context);
    if (nav.canPop()) {
      nav.pop();
    } else {
      replaceAllWithTab('home');
    }
  }
}
