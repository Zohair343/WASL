# Migration report: WASL React Native (Expo SDK 58) → Flutter

Source of truth: `wasl-rn` (kept untouched in a separate directory). Everything below was derived from reading
that code and assets, not assumed. **Legend:** ✅ verified (how is stated) · 🟡 implemented, not verifiable in this
environment (needs a device / macOS) · ⛔ blocked on something only you can supply.

## What the original app actually contains

Screens/routes: welcome, 4 tabs (home, camera, translate, settings), dictionary, sign detail, learn, lesson, quiz,
saved, history, about, sign-language selection, translation-service settings, AARIZ look. Features: 3D avatar
(procedural rig + IK + handshape/timeline engine, three.js on expo-gl), demo rule-based text→gloss engine, optional
remote translation API, **simulated** camera recognition (the original never looked at the video and labels results
as simulated), expo-speech read-aloud, expo-speech-recognition voice input, English/Urdu with RTL, local storage
(AsyncStorage), reduced motion, left-handed mirroring. It has **no** accounts, backend, notifications, deep links
beyond the `wasl` scheme, background tasks, ML models, light theme (dark only) or analytics.

## Checklist

| Original feature | Flutter implementation | Status |
|---|---|---|
| Brand splash (3D-turn WASL→وصل, rings, glow; full/quick/still variants; tap to skip) | `ui/brand_splash.dart` | ✅ screenshots (first launch) |
| Welcome: AARIZ turns 180°, waves, greets EN+Urdu, bubble, Signer/Non-Signer sheet, skip, hear-AARIZ | `screens/welcome.dart`, `avatar/controller.dart` | ✅ widget test + screenshots; TTS 🟡 |
| Tabs shell with floating nav, lazy tabs, back → Home | `screens/tabs_shell.dart`, `ui/chrome.dart` | ✅ widget tests |
| Home: title, avatar stage, mode buttons, Explore orb (drag/tap, spring, arc options, idle peek) | `screens/home.dart`, `ui/chrome.dart` | ✅ screenshots; drag feel 🟡 |
| Aura background, glass surfaces, pastel mode buttons, coin lockup, language toggle | `ui/kit.dart` | ✅ screenshots vs original screenshot |
| 3D avatar AARIZ (GLB model: hands/fingers, face, blink/gaze, IK arms, entrance, orbit/pinch, tools) | `engine/avatar/*`, `avatar/*` | ✅ engine tests; accuracy test; screenshots; see "Character model" |
| Text → Sign: composer, quick phrases, translate, subtitle highlight, caption, chips (per-sign replay), play/pause/speed, save, share, about dialog, history link | `screens/translate.dart`, `ui/player.dart` | ✅ widget tests + screenshots; share sheet 🟡 |
| Demo engine (omissions, time-first, WH-last, negation, fingerspelling, lemmatisation, NMM overlays) | `engine/translation/demo_engine.dart` | ✅ ported 1:1, same expectations as `translation.test.mjs` |
| Remote translation API (`/v1/capabilities`, `/v1/translate`, headers, retry, timeout, validation, never silently falls back) | `engine/translation/remote_engine.dart`, `service.dart` | ✅ tests with mock HTTP (same cases as `remote.test.mjs`) |
| Sign library, validation, search, token resolution, 53-sign ASL demo pack (copied byte-for-byte) | `engine/signs/*`, `assets/data/ase-demo.json` | ✅ tests (every sign valid, IK on every keyframe) |
| Sign → Text (camera): permission flow, live preview, framing guide, start/stop, 10 s cap, timer, result, Yes/Edit/Done, copy, read aloud, clear, simulated badge | `screens/camera.dart` | ✅ permission screen screenshot; live camera 🟡 |
| Read-aloud (EN/UR) | `services/speech.dart` (flutter_tts) | 🟡 needs device |
| Voice input (mic → text, partial results, errors) | `services/speech.dart` (speech_to_text) | 🟡 needs device. **Improvement:** works in a normal build (the original needed an Expo dev build) |
| Settings: language, mode, reduced motion, replay intro, sign language, AARIZ look, service, captions, left-handed, clear history, reset, about | `screens/settings.dart` | ✅ widget test (persistence + Urdu switch) |
| Dictionary (search, categories, alphabet/numbers grid, recents, favourites) + sign detail (favourite, related, use in translator) | `screens/dictionary.dart`, `sign_detail.dart` | ✅ widget test + screenshots |
| Learn: lessons with progress, lesson player, 10-question quiz with best score | `screens/learn.dart` | ✅ widget tests + screenshots |
| Saved (translations/favourite signs), History (search, save, delete, clear) | `screens/saved.dart`, `history.dart` | ✅ screenshots + store tests |
| Languages screen (capability matrix), Service screen (test connection), AARIZ look (swatches, framing) , About | `screens/*` | ✅ screenshots |
| English / Urdu UI, RTL layout, Nastaliq typography (strings generated from the original `i18n.js`) | `engine/strings.dart`, `Directionality` | ✅ screenshots (Urdu home/translate/settings/camera/learn) |
| Persistence with the same keys/JSON (`wasl.v1.*`), corrupt-value safe, history cap 200, recents 24 | `engine/store.dart` | ✅ store tests |
| **Existing users keep their data** (settings, onboarding flag, history, saved, favourites, progress, quiz best) | `services/legacy_migration.dart` + `MainActivity.kt` (Android `RKStorage` SQLite) + `LegacyStorage.swift` (iOS `RCTAsyncLocalStorage_V1`) | 🟡 logic unit-tested (`importLegacy`); the native readers need a real upgrade-over-RN-install test |
| App id / name / icons / adaptive icon / splash colour+logo / permissions / portrait | `android/`, `ios/` | ✅ Android debug APK built (see below); iOS 🟡 |
| Web target (the original also ran in a browser) | `web/` | see "Builds" |

## Verification performed (in this environment)

* `dart analyze lib test` — no errors, no warnings (a few style `info` hints).
* `flutter test` — **44 tests pass**: 7 ported animation tests (skeleton, thumb-touch IK for every handshape, wrist IK
  accuracy for every reachable keyframe of every sign, animator transport, left-handed mirror), ported
  translation/library/remote tests, store tests, and widget flows (first-launch welcome → tab, translate → history,
  validation messages, settings persistence, Urdu/RTL switch, dictionary → sign → favourite, lesson progress, quiz).
* Found and fixed while testing: `vector_math`'s `Quaternion.rotate` applies the *inverse* rotation (all rotations use
  `qrot()` now); animator events firing during build; an overflowing quiz row; English text getting RTL paragraph
  direction in the Urdu UI.
* Screenshots of every screen were produced by the real app in the test renderer and compared by eye with
  `wasl-rn/docs/screenshots/wasl-rn.png` (layout, colours, typography, avatar proportions, nav, orb match). A
  pixel-diff against the original app was **not** done (the RN app cannot be run here).
* Renderer benchmark (AOT, this server CPU): 540×600 → ≈13.6 ms/frame, 400×440 → ≈9.5 ms. Phones will differ.

## Character model (added after the first migration)

The procedural AARIZ was replaced by the supplied **Aariz_2.glb** character. The sign engine, IK solver, handshapes
and animator are unchanged: they pose an invisible driver rig whose proportions/landmarks are measured from the model
(`assets/avatar/profile.json`) and `lib/avatar/retarget.dart` copies that pose onto the model's bones. Details and how
to swap models again: `docs/AVATAR.md`.

* ✅ Retargeting accuracy test over all 53 signs: model wrists within **0.7 cm** of the IK targets (mean 0.28 cm).
* ✅ Screenshots of body signs, fingers, blink / jaw / brows / smile, welcome entrance; background-isolate renderer
  produces byte-identical frames to the synchronous one (test).
* 🟡 Speed: this server (JIT test run) takes ≈31–40 ms/frame at 540×750; the release build and phones will differ.
  Rendering runs on a background isolate (UI thread < 1 ms/frame); web falls back to the UI thread and will be slow.
* The procedural AARIZ is still in the code as a fallback if the model files fail to load.
* Differences: swatches for *skin* and *hair* tint the model textures, the *top colour* swatch is hidden (the outfit is
  part of the model); twist bones/legs are not animated; no normal maps; expressions are driven by moving face bones
  (subtler than blend shapes would be).

## Differences from the original (and why)

1. **3D rendering.** three.js/expo-gl has no drop-in Flutter equivalent that works on every target
   (`three_dart`/`flutter_gl` are unmaintained, `flutter_scene` is experimental). AARIZ is therefore drawn by a
   built-in **software renderer** (z-buffer, same meshes/rig/camera/lights, Lambert + GGX, ACES tone mapping).
   Cloth/hair use per-vertex lighting and skip specular for speed; render resolution is capped at 1.5× logical size
   (1× in the optional `lowPower` setting, 30 fps) and smoothed by the GPU, so edges are slightly softer than MSAA.
   No shadow-map (the original had none enabled) — the blob shadow is a painted gradient.
2. **Icons**: Lucide font (`lucide_icons_flutter`) instead of `lucide-react-native`; play/pause use Material glyphs.
3. **About screen text** that named React Native / Expo / three.js / expo-speech was updated to describe the Flutter
   build; all other content is unchanged. The ✓ in the language list relies on the platform font fallback.
4. **Speech rate**: expo-speech `rate 0.95` has no exact flutter_tts equivalent; 0.5 (platform "normal") is used.
5. **Camera mirroring**: the front-camera preview uses the `camera` plugin's default selfie behaviour.

## Not verified / needs you

* Real-device checks: live camera preview + permission dialogs, microphone/speech recognition, TTS, haptics, share
  sheet, frame rate and memory on a phone, the legacy-data import on a device that has the React Native build
  installed, notch/gesture-bar insets.
* iOS: `ios/` is configured (permissions, icons, launch screen, Swift importer) but cannot be built on Linux. This
  Flutter version uses Swift Package Manager for iOS plugins; `permission_handler` may need its permission macros
  enabled per its docs if Xcode reports missing camera/microphone permission code.
* Signing credentials (Android keystore, Apple team/profile) — see README.
* The PSL sign pack and a real recogniser are, as in the original, **not** present (the app says so on screen).

## Builds (last run in this environment)

| Target | Result |
|---|---|
| `flutter build apk --debug` | ✅ built; manifest checked with `apkanalyzer`: package `app.wasl`, label `WASL`, minSdk 24 |
| `flutter build apk --release` | ✅ built (≈58 MB, signed with the **debug** key until you add yours) |
| `flutter build web` | ✅ built; served locally and opened in Chromium: welcome flow, avatar, fonts and Urdu shaping render, no console errors |
| `flutter build ios` | ⛔ needs macOS/Xcode — not attempted |

Screenshots of the Flutter build are in `docs/screenshots/`.
