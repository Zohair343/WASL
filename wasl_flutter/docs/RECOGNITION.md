# Sign → Text: on-device recognition + LLM sentence

What runs where

| Stage | Where | Needs internet? |
|---|---|---|
| Camera frames → MediaPipe **Holistic Landmarker** (the original `holistic_landmarker.task`) | phone (worker isolate, native MediaPipe runtime) | no |
| Landmarks → sign start/end detection → feature vector → **PSL classifier** (exported `sign_model.keras`, full float32) | phone (same worker isolate) | no |
| Top-3 glosses (+ confidences) per sign → **Gemini sentence builder** (`gloss_llm.py`, unchanged) | **your server** (`FYP_Backend/llm_server.py`) | **yes** |

So recognition is offline; the *sentence* needs connectivity to your server, which calls Gemini. The Gemini key lives
only on that server. The phone sends gloss words and confidences only — never video or images.

## 1. Run the sentence server

```bash
cd FYP_Backend
pip install flask google-genai waitress
cp .env.example .env        # then put your real GEMINI_API_KEY in .env
python llm_server.py --host 0.0.0.0 --port 8000
```

Production: run `waitress-serve --listen=127.0.0.1:8000 llm_server:app` behind an HTTPS reverse proxy (Caddy / nginx /
a cloud load balancer). The app only accepts `https://` URLs (plain `http://` only for `localhost`, `127.0.0.1`,
`10.0.2.2`). Optional hardening: set `WASL_SERVER_TOKEN` on the server and `--dart-define=WASL_LLM_TOKEN=…` in the
app (a token inside an APK can be extracted — it only deters casual abuse) and keep `WASL_RATE_PER_MIN`.

Nothing is deployed by this delivery. Until you host the server somewhere reachable, recognition works but no
sentence can be produced.

## 2. Build / run the app

The server URL is a build-time define (no key is ever compiled in):

```bash
flutter pub get
flutter run --dart-define=WASL_LLM_URL=https://your-host.example                 # debug, USB phone
flutter build apk --release --dart-define=WASL_LLM_URL=https://your-host.example # release APK
# APK: build/app/outputs/flutter-apk/app-release.apk
```

Local development on a USB phone with the server on your computer (no HTTPS needed for 127.0.0.1):

```bash
python llm_server.py --port 8000          # on the computer
adb reverse tcp:8000 tcp:8000             # phone's 127.0.0.1:8000 -> computer
flutter run --release --dart-define=WASL_LLM_URL=http://127.0.0.1:8000
```

Requirements: Android 9+ (API 28, raised from Flutter's default 24 because Google's MediaPipe runtime needs it),
arm64 / armv7 / x86_64 devices. iOS 15+ is configured but **not built or tested** (no macOS here).
Web/desktop builds keep working but do not run recognition.

## 3. How a capture behaves (unchanged UI)

Start → camera frames are analysed; each finished sign (hands raised, then lowered ≥ 0.25 s) is classified. After
3 s without a new sign, or when you press Stop, the signs collected so far are sent to the server and the returned
sentence replaces the text in the existing result card. Rules copied from `live_llm.py`: a sign is kept when its
top-1 confidence ≥ 0.20, at most the last 8 signs are queued, only one request at a time, sentences *replace* each
other. A sign still in progress when you press Stop is dropped (same as the desktop demo).

If the server is unreachable, returns an error, or the LLM was not used (`fallback: true` — e.g. no key / rules
broken twice), **nothing is shown** instead of the raw glosses. The app has no existing wording for these failures, so
none was added (see the report's "open decisions").

## 4. Re-exporting the model

```bash
cd FYP_Backend
pip install tensorflow tf2onnx onnx onnxruntime mediapipe opencv-python-headless numpy
python mobile_export/export_for_mobile.py --out ../wasl_flutter/assets/recognition
```

## 5. Tests and checks

```bash
flutter test                                   # all app tests incl. recognition parity (needs test/golden/)
flutter test test/recognition_parity_test.dart # Dart port == original Python (features, model, live logic)
flutter test test/frame_convert_test.dart      # camera frame conversion vs NumPy/OpenCV
flutter test test/recognition_worker_e2e_test.dart  # real landmarker + classifier end to end (desktop host)
dart compile exe tool/recognition_bench.dart -o /tmp/rbench && /tmp/rbench

# regenerate golden data from the ORIGINAL Python code (needs the backend venv)
python mobile_export/make_golden.py --out ../wasl_flutter/test/golden/recognition_golden.json
python mobile_export/test_llm_server.py        # server wrapper tests (fake Gemini client)
```

## 6. Measuring on a phone (build-time options, all off by default)

| `--dart-define=` | Effect |
|---|---|
| `WASL_DEBUG=true` | after Stop, the existing toast shows capture statistics (below). Not in normal builds. |
| `WASL_CAM_PRESET=high` (or `veryHigh`) | camera/analysis resolution 1280x720 (1920x1080) instead of 720x480. Frames are still downscaled to 640 px wide exactly like the desktop `resize_frame`. |
| `WASL_CAM_FPS=30` | request a fixed 30 fps from the camera |

Statistics line: `fps | frame size, format, sensor rotation | pose/hands/both-hands detected % | mp = MediaPipe ms per frame,
conv = frame conversion ms | signs, short segments`.

Reading it: low `fps` with high `mp` = the phone CPU is the limit; low `hands %` = the hands are not being found
(framing, distance, light, resolution); `pose 0%` = wrong orientation; `signs 0` with good hands = the "lower your
hands between signs" rule is not being met.

## 7. Performance changes (after the first phone measurements: 1.9-2.7 fps, mp ~210-240 ms, conv 145-200 ms)

* **No automatic stop.** Recognition runs until you press Stop (the original 10 s cut-off is removed; the on-screen timer now shows m:ss).
* **Frame conversion** rewritten (2x2 chroma sharing, table look-ups, one linear rotate/mirror index): byte-identical to the
  previous implementation (test `frame_convert_test`), ~2x faster on the test machine; resize uses OpenCV's 11-bit
  fixed-point arithmetic (within 1 level of `cv2.resize`).
* **Pipelining.** While MediaPipe processes frame N, the worker already converts frame N+1; MediaPipe always takes the
  newest converted frame. Per-frame time is now max(conversion, MediaPipe) instead of their sum.
* **Camera size.** The default stays `medium` (720x480 -> 480x720 portrait = about the pixel count of the 640x480 laptop
  webcam). `WASL_CAM_PRESET=high` makes every frame ~2.7x bigger (more conversion + resize work) - use it only to compare.
* Not changed: model, weights, preprocessing math, thresholds, MediaPipe task and its settings. MediaPipe's own time per
  frame is the remaining limit (the package exposes no thread/GPU option for the Holistic task on Android).
