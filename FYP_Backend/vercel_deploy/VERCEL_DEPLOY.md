# Deploy the WASL sentence server on Vercel (Windows / PowerShell)

Result: a permanent HTTPS address like `https://wasl-server.vercel.app` that the phone app calls. No laptop, no
cloudflared tunnel, nothing to start. The Gemini key lives only in Vercel's settings.

What this server does: receives the signs the phone recognised (gloss words + confidences) and returns one English
sentence built by Gemini with your unchanged `gloss_llm.py`. Sign recognition itself stays on the phone.

## 0. What you need
- A Vercel account (https://vercel.com/signup - "Continue with GitHub/Google/Email").
- Node.js LTS (https://nodejs.org) so you can run the `vercel` command.
- Your Gemini API key (https://aistudio.google.com/apikey) - a NEW one, not the one from the old archive.

## 1. Install the Vercel command
```powershell
npm install -g vercel
vercel --version
```

## 2. Log in
```powershell
cd "E:\...\FYP_Backend\vercel_deploy"      # THIS folder (it contains api\, vercel.json, requirements.txt)
vercel login
```
Follow the browser prompt.

## 3. Create the project (first deploy)
```powershell
vercel
```
Answer the questions: *Set up and deploy?* **Y** -> scope: your account -> *Link to existing project?* **N** ->
project name e.g. **wasl-server** -> directory **./** -> accept the defaults. It deploys a preview and prints a URL.
(The preview will not work yet: the environment variables are missing.)

## 4. Add the secret settings (Production)
```powershell
vercel env add GEMINI_API_KEY production      # paste your key when asked
vercel env add GEMINI_MODEL production        # e.g.  gemini-2.5-flash
vercel env add WASL_SERVER_TOKEN production   # make up a long random secret, e.g. 32+ characters
```
(You can also do this in the dashboard: Project -> Settings -> Environment Variables.)
Never put the key in a file you upload. The folder's `.vercelignore` already excludes `.env`.

## 5. Deploy to production
```powershell
vercel --prod
```
It prints the production address, e.g. `https://wasl-server.vercel.app`. Use THAT address (not the long
random-looking preview/deployment URLs).

## 6. Test it
```powershell
Invoke-RestMethod https://wasl-server.vercel.app/healthz
# expect:  ok : True   llm : True   model : gemini-2.5-flash

Invoke-RestMethod -Method Post -Uri https://wasl-server.vercel.app/v1/sentence -ContentType "application/json" `
  -Headers @{ "X-WASL-Token" = "YOUR-TOKEN" } `
  -Body '{"slots":[[{"gloss":"I","confidence":0.7}],[{"gloss":"hungry","confidence":0.6}]]}'
# expect:  fallback : False   sentence : I am hungry.
```
Also open `https://wasl-server.vercel.app/healthz` in a private/incognito browser window. If Vercel asks you to
log in instead of showing JSON, "Deployment Protection" is blocking the public: Project -> Settings ->
Deployment Protection -> turn off protection for Production (or use the production domain), then redeploy.

## 7. Build the app ONCE with this address
```powershell
cd "E:\...\wasl_flutter"
flutter build apk --release --split-per-abi `
  --dart-define=WASL_LLM_URL=https://wasl-server.vercel.app `
  --dart-define=WASL_LLM_TOKEN=YOUR-TOKEN
```
(add `--dart-define=WASL_DEBUG=true` only if you want the stats line). The address never changes, so you do not need
to rebuild again unless you change it. The token inside the APK can be extracted by someone determined: it only
stops casual use. Keep the Gemini quota/billing limits in mind (the key is yours).

## 8. Day-to-day
- Change the model or key: `vercel env rm GEMINI_MODEL production`, `vercel env add ...`, then `vercel --prod`.
- See errors: `vercel logs https://wasl-server.vercel.app` or Project -> Logs in the dashboard.
- You can stop the laptop server and cloudflared for good.

## Troubleshooting
| Symptom | Likely cause / fix |
|---|---|
| `/healthz` shows `llm : False` | `GEMINI_API_KEY` missing for **Production**; add it and run `vercel --prod` again |
| `fallback : True` | Gemini failed: wrong/expired key, wrong model name, quota (see `vercel logs`, line `sentence fallback/warning`) |
| 401 | the app was built without (or with a different) `WASL_LLM_TOKEN` |
| 429 | more than `WASL_RATE_PER_MIN` (default 30) requests a minute from one address |
| Login page instead of JSON | Deployment Protection (step 6) |
| 504 / timeout | Gemini too slow: use a faster model; `maxDuration` is 60 s in `vercel.json` (if your plan does not allow 60, the deploy tells you - lower it) |
| First request after a quiet period is slow | normal "cold start" of serverless functions (about a second or two) |

## Notes and limits (check Vercel's current terms)
- The free Hobby plan is meant for personal, non-commercial use and has usage limits; a commercial/public app needs a paid plan.
- The rate limiter is "best effort": every serverless instance counts separately.
- Files: `api/server.py` = the server; `api/gloss_llm.py` = your original, unchanged; `api/gloss_config.py` = the 48 glosses
  (generated from `models/config.json`; regenerate if you retrain with different signs).
