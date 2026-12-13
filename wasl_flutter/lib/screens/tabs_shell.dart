// The four main tabs (home, camera, translate, settings) with the floating nav.
// Tabs mount lazily and keep their state, like Expo Router's <Tabs>.
import 'package:material_ui/material_ui.dart';

import '../nav.dart';
import '../ui/chrome.dart';
import 'camera.dart';
import 'home.dart';
import 'settings.dart';
import 'translate.dart';

class TabsShell extends StatefulWidget {
  const TabsShell({super.key});
  @override
  State<TabsShell> createState() => _TabsShellState();
}

class _TabsShellState extends State<TabsShell> {
  final Set<int> _visited = {};

  @override
  void initState() {
    super.initState();
    _visited.add(Nav.tab.value);
    Nav.tab.addListener(_changed);
  }

  void _changed() => setState(() => _visited.add(Nav.tab.value));

  @override
  void dispose() {
    Nav.tab.removeListener(_changed);
    super.dispose();
  }

  Widget _tab(int i) => switch (i) {
    0 => const HomeScreen(),
    1 => const CameraScreen(),
    2 => const TranslateScreen(),
    _ => const SettingsScreen(),
  };

  @override
  Widget build(BuildContext context) {
    final current = Nav.tab.value;
    return PopScope(
      // back from another tab returns to the first tab (Expo Router default), then exits
      canPop: current == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && current != 0) Nav.tab.value = 0;
      },
      child: Stack(
        children: [
          Positioned.fill(
            child: Stack(
              children: [
                for (var i = 0; i < 4; i++)
                  if (_visited.contains(i))
                    Positioned.fill(
                      child: Offstage(
                        offstage: i != current,
                        child: TickerMode(enabled: i == current, child: _tab(i)),
                      ),
                    ),
              ],
            ),
          ),
          NavBar(
            items: Nav.tabNames,
            active: Nav.tabNames[current],
            onSelect: (name, focused) {
              if (!focused) Nav.goTab(name);
            },
          ),
        ],
      ),
    );
  }
}
