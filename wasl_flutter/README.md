# WASL · وصل — Flutter

Real-time, two-way **Pakistan Sign Language** communication with the 3D signing avatar **AARIZ (عارض)**.
Final Year Design Project (CT-499), Department of Computer Science & IT, NED University of Engineering & Technology.

This is the Flutter port of the React Native (Expo) app `wasl-rn`. It keeps the application id `app.wasl`,
the storage keys, the design, the screens and the behaviour of the original. See **[MIGRATION.md](MIGRATION.md)**
for the full feature checklist, verification results and the (few) differences.

## Requirements

| Tool | Version used |
|---|---|
| Flutter | 3.50.0 stable (Dart 3.14) |
| Android | SDK platform 35–37, build-tools 36, JDK 17+ (JDK 21 used) |
| iOS | Xcode 16+ on macOS (not buildable on Linux) |

No API keys or secrets are needed. The optional translation service URL is typed into *Settings → Translation
service* at runtime (HTTPS only) and is stored on the device.

## Setup, run, test, build

```bash
flutter pub get
```

```bash
flutter run                      # device / emulator
```

```bash
flutter analyze
```

```bash
flutter test                     # 44 tests: engine parity with the JS tests, store, remote API, widget flows
```

```bash
SHOTS_DIR=/tmp/shots flutter test test/screenshots_test.dart       # PNG screenshots of every screen
```

```bash
dart compile exe tool/bench.dart -o /tmp/bench && /tmp/bench 540 600   # AOT renderer benchmark
```

```bash
flutter build apk --release      # Android (see "Release signing")
flutter build appbundle --release
flutter build ios --release      # macOS only
flutter build web                # browser build
```

## Release signing (you must supply this)

The original app's keystore / Apple signing identity are **not** part of the source archive. To ship an update to
the existing store listings (`app.wasl`) you must sign with the *same* key:

1. Android: copy `android/key.properties.example` to `android/key.properties`, fill in your keystore, and add the
   signing block described there to `android/app/build.gradle.kts` (the release build currently falls back to the
   debug key so `flutter run --release` works).
2. iOS: set your Team / provisioning profile in Xcode (bundle id `app.wasl`).

## Project structure

```
lib/
  main.dart, app.dart, nav.dart, theme.dart, brand.dart, lessons.dart
  engine/        platform-independent engine (port of src/engine): store, i18n, languages, translation
                 (demo + remote), sign library, fingerspelling, rig, handshapes, IK pose solver, timeline, animator
  avatar/        GLB model loader, skinning software 3D renderer (+ background isolate), retargeting onto the
                 model's bones, controller (entrance, play), AvatarStage widget
  ui/            kit (aura, glass, buttons, chips, mode buttons, coin lockup), chrome (screen scaffold,
                 floating nav, Explore orb, toast, dialog), lists, player, brand splash
  screens/       welcome, tabs shell, home, camera, translate, settings, dictionary, sign detail, learn/lesson/quiz,
                 saved, history, languages, service, avatar settings, about
  services/      speech (TTS + speech recognition), legacy_migration (React Native storage import)
  state/         app_state (settings, language, library, toast), splash signal
assets/          brand artwork, icons, fonts (Plus Jakarta Sans, Noto Nastaliq Urdu), sign pack JSON
android/ ios/    native config: permissions, launch screen, icons, legacy storage importers
test/            engine / store / remote / widget-flow tests + screenshot harnesses
tool/bench.dart  renderer benchmark (procedural rig)
tool/convert_avatar_glb.py   GLB → app assets + rig profile (see docs/AVATAR.md)
```
