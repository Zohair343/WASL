# Run the Gemini sentence server on your laptop (Windows / PowerShell)

The Gemini key stays on your laptop. The phone only sends sign words + confidences to this small server.

## A. One-time setup

1. Install **Python 3.10–3.12** from python.org (tick "Add Python to PATH").
2. Open PowerShell in the `FYP_Backend` folder:
   ```powershell
   cd path\to\FYP_Backend
   python -m venv venv
   .\venv\Scripts\Activate.ps1
   pip install flask google-genai waitress
   ```
   (If activation is blocked: `Set-ExecutionPolicy -Scope Process Bypass` and try again.)
3. Create the key file: copy `.env.example` to `.env` and edit it:
   ```
   GEMINI_API_KEY=your-real-key
   GEMINI_MODEL=gemini-3.5-flash-lite
   ```
   Get a key at https://aistudio.google.com/apikey . Never share/commit `.env`.
   (Your old key was in the archive you sent me - create a new one and delete the old.)

## B. Start the server (every time)

```powershell
cd path\to\FYP_Backend
.\venv\Scripts\Activate.ps1
python llm_server.py --port 8000
```
It prints `LLM: Gemini <model>`. If it prints `OFF (no GEMINI_API_KEY)`, fix `.env`.

Test it (second PowerShell window):
```powershell
curl.exe http://127.0.0.1:8000/healthz
curl.exe -X POST http://127.0.0.1:8000/v1/sentence -H "Content-Type: application/json" -d "{\"slots\":[[{\"gloss\":\"I\",\"confidence\":0.7}],[{\"gloss\":\"hungry\",\"confidence\":0.6}]]}"
```
You should get `"fallback": false` and a sentence like "I am hungry." (`"fallback": true` = Gemini was not used.)

## C. Connect the phone (pick ONE)

**Option 1 - USB cable (simplest, no HTTPS needed)**
1. Phone: enable Developer options + USB debugging; plug in; accept the prompt.
2. Install Flutter + Android SDK on the laptop (https://docs.flutter.dev/get-started/install).
3. ```powershell
   adb reverse tcp:8000 tcp:8000
   cd path\to\wasl_flutter
   flutter pub get
   flutter run --release --dart-define=WASL_LLM_URL=http://127.0.0.1:8000
   ```
   Keep the cable connected and the server running while testing.

**Option 2 - phone on any network, via an HTTPS tunnel (no cable after install)**
The app refuses plain `http://` to a LAN IP (`192.168.x.x`); it needs HTTPS. Use a free tunnel:
```powershell
winget install Cloudflare.cloudflared
cloudflared tunnel --url http://127.0.0.1:8000
```
It prints `https://something.trycloudflare.com`. Build the APK with that URL:
```powershell
flutter build apk --release --split-per-abi --dart-define=WASL_LLM_URL=https://something.trycloudflare.com
```
APK: `build\app\outputs\flutter-apk\app-arm64-v8a-release.apk` (install on most phones). The tunnel URL changes each
time you restart cloudflared, so rebuild then. The laptop must be on with the server + tunnel running.
Optional protection: set `WASL_SERVER_TOKEN=somesecret` before starting the server and add
`--dart-define=WASL_LLM_TOKEN=somesecret` to the build.

## D. Troubleshooting
- Nothing appears after signing: check the server window prints a `POST /v1/sentence` line; if not, the URL/tunnel/`adb reverse` is wrong.
- `fallback: true`: key missing/invalid, quota, or Gemini model name wrong (`python gloss_llm.py --list-models`).
- Sentence appears only ~3 s after you stop signing, or when you press Stop: that is the designed pause rule.
