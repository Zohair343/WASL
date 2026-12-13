import 'package:material_ui/material_ui.dart';

import 'nav.dart';
import 'screens/about.dart';
import 'screens/avatar_settings.dart';
import 'screens/dictionary.dart';
import 'screens/history.dart';
import 'screens/languages.dart';
import 'screens/learn.dart';
import 'screens/saved.dart';
import 'screens/service.dart';
import 'screens/sign_detail.dart';
import 'screens/tabs_shell.dart';
import 'screens/welcome.dart';
import 'state/app_state.dart';
import 'theme.dart';
import 'ui/brand_splash.dart';
import 'ui/chrome.dart';

class WaslApp extends StatelessWidget {
  const WaslApp({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    return AppScope(
      state: state,
      child: Builder(
        builder: (context) {
          final app = context.app;
          return MaterialApp(
            title: 'WASL',
            debugShowCheckedModeBanner: false,
            navigatorKey: Nav.key,
            theme: ThemeData(
              brightness: Brightness.dark,
              scaffoldBackgroundColor: AppColors.background,
              fontFamily: Fonts.sans,
              splashFactory: NoSplash.splashFactory,
              colorScheme: ColorScheme.fromSeed(seedColor: AppColors.primary, brightness: Brightness.dark, surface: AppColors.surface),
              textSelectionTheme: TextSelectionThemeData(
                cursorColor: AppColors.primaryText,
                selectionColor: AppColors.primary.withValues(alpha: 0.4),
                selectionHandleColor: AppColors.primaryText,
              ),
            ),
            locale: Locale(app.isRTL ? 'ur' : 'en'),
            builder: (context, child) => Directionality(
              textDirection: app.isRTL ? TextDirection.rtl : TextDirection.ltr,
              child: Material(
                type: MaterialType.transparency,
                child: DefaultTextStyle(
                  style: const TextStyle(fontFamily: Fonts.sans),
                  child: Stack(
                    children: [
                      Positioned.fill(child: child!),
                      const Toast(),
                      const BrandSplash(),
                    ],
                  ),
                ),
              ),
            ),
            initialRoute: app.onboarded ? '/tabs' : '/welcome',
            onGenerateRoute: (settings) {
              final name = settings.name ?? '/';
              Widget Function(BuildContext)? b;
              if (name == '/tabs') {
                b = (_) => const TabsShell();
              } else if (name == '/welcome') {
                b = (_) => const WelcomeScreen();
              } else if (name == '/dictionary') {
                b = (_) => const DictionaryScreen();
              } else if (name == '/learn') {
                b = (_) => const LearnScreen();
              } else if (name.startsWith('/learn/')) {
                final id = Uri.decodeComponent(name.substring(7));
                b = (_) => LessonRoute(id: id);
              } else if (name == '/saved') {
                b = (_) => const SavedScreen();
              } else if (name == '/history') {
                b = (_) => const HistoryScreen();
              } else if (name == '/about') {
                b = (_) => const AboutScreen();
              } else if (name == '/languages') {
                b = (_) => const LanguagesScreen();
              } else if (name == '/avatar') {
                b = (_) => const AvatarSettingsScreen();
              } else if (name == '/service') {
                b = (_) => const ServiceScreen();
              } else if (name.startsWith('/sign/')) {
                final id = Uri.decodeComponent(name.substring(6));
                b = (_) => SignDetailScreen(id: id);
              }
              if (b == null) return null;
              return Nav.route(b, name: name);
            },
          );
        },
      ),
    );
  }
}
