"""
HTTP wrapper around the EXISTING gloss_llm.SentenceBuilder (unchanged), so the Flutter app never holds
the Gemini key. The phone sends the recognised signs (top-3 glosses + confidences per sign, exactly what
live_llm.py sends today); this service calls Gemini with the same system prompt / rules / retry /
validation as the desktop demo and returns the sentence.

    pip install flask google-genai        (waitress or gunicorn for production)
    GEMINI_API_KEY and GEMINI_MODEL come from .env / the environment, exactly as for gloss_llm.py.

    python llm_server.py --host 0.0.0.0 --port 8000
    # production:  waitress-serve --listen=0.0.0.0:8000 llm_server:app     (behind an HTTPS reverse proxy)

Endpoints
    GET  /healthz            -> {"ok": true, "llm": true|false}
    POST /v1/sentence        {"slots": [[{"gloss": "I", "confidence": 0.71}, ... up to 3], ...]}
                          -> {"sentence", "chosen", "switched", "source", "fallback"}
         "fallback": true means the LLM was NOT used (no key, API failure, or rules broken twice) and
         "sentence" is only the top-1 glosses joined - clients must not present that as a translation.

Optional protection: set WASL_SERVER_TOKEN and the app must send it as header X-WASL-Token. A token that
ships inside an app can be extracted, so treat it as a deterrent only; use HTTPS + the built-in rate limit
(WASL_RATE_PER_MIN, default 30 requests/minute/IP) and keep the Gemini key server-side.
"""
from __future__ import annotations

import argparse
import hmac
import json
import os
import threading
import time
from collections import defaultdict, deque
from pathlib import Path

from flask import Flask, jsonify, request

import gloss_llm                                   # unchanged desktop module (also loads .env)
from gloss_llm import DEFAULT_MODEL, SentenceBuilder
from translate_ur import translate_to_urdu

HERE = Path(__file__).resolve().parent
CFG = json.loads((HERE / "models" / "config.json").read_text())
GLOSSES = set(CFG["glosses"])
MAX_SIGNS = 8                                     # live_llm.py --max-signs default
MAX_BODY = 16 * 1024

app = Flask(__name__)
app.config["MAX_CONTENT_LENGTH"] = MAX_BODY

_client_lock = threading.Lock()
_shared_client = None
_client_override = None                            # tests inject a fake Gemini client here


def _client():
    """One shared Gemini client (the same object SentenceBuilder would create)."""
    global _shared_client
    if _client_override is not None:
        return _client_override
    with _client_lock:
        if _shared_client is None:
            _shared_client = SentenceBuilder(model=DEFAULT_MODEL)._get_client()
        return _shared_client


_hits = defaultdict(deque)
_hits_lock = threading.Lock()


def _rate_limited(ip: str) -> bool:
    limit = int(os.environ.get("WASL_RATE_PER_MIN", "30"))
    if limit <= 0:
        return False
    now = time.monotonic()
    with _hits_lock:
        q = _hits[ip]
        while q and now - q[0] > 60:
            q.popleft()
        if len(q) >= limit:
            return True
        q.append(now)
        if len(_hits) > 10000:                     # bound memory
            for k in [k for k, v in _hits.items() if not v][:5000]:
                _hits.pop(k, None)
    return False


def _bad(msg, code=400):
    return jsonify(error=msg), code


def _parse_slots(body):
    if not isinstance(body, dict) or not isinstance(body.get("slots"), list):
        raise ValueError("body must be {\"slots\": [...]}")
    raw = body["slots"]
    if not 1 <= len(raw) <= MAX_SIGNS:
        raise ValueError(f"slots must hold 1..{MAX_SIGNS} signs")
    slots = []
    for i, s in enumerate(raw):
        if not isinstance(s, list) or not 1 <= len(s) <= 3:
            raise ValueError(f"slot {i + 1}: need 1..3 candidates")
        cands = []
        for c in s:
            g, conf = (c.get("gloss"), c.get("confidence")) if isinstance(c, dict) else (None, None)
            if g not in GLOSSES:
                raise ValueError(f"slot {i + 1}: unknown gloss")
            if isinstance(conf, bool) or not isinstance(conf, (int, float)) or not 0.0 <= conf <= 1.0:
                raise ValueError(f"slot {i + 1}: confidence must be a number in [0, 1]")
            cands.append((g, float(conf)))
        slots.append(cands)
    return slots


@app.get("/healthz")
def healthz():
    return jsonify(ok=True, llm=_client() is not None)


@app.post("/v1/sentence")
def sentence():
    token = os.environ.get("WASL_SERVER_TOKEN")
    if token and not hmac.compare_digest(request.headers.get("X-WASL-Token", ""), token):
        return _bad("unauthorized", 401)
    if _rate_limited(request.remote_addr or "?"):
        return _bad("rate limited", 429)
    body = request.get_json(silent=True)
    try:
        slots = _parse_slots(body)
    except ValueError as e:
        return _bad(str(e))
    lang = "ur" if isinstance(body, dict) and body.get("lang") == "ur" else "en"   # optional; default English
    builder = SentenceBuilder(model=DEFAULT_MODEL, client=_client())
    r = builder.build(slots)                       # same prompt, rules, retry and validation as live_llm.py
    # Transient network failures (DNS "getaddrinfo failed", connection reset, timeout) are retried a few times;
    # key / quota / model errors and rule-breaking answers are NOT retried (the desktop logic already handles those).
    for attempt in range(3):
        w = str(r.get("warning", ""))
        transient = r.get("source") == "fallback" and w.startswith("LLM call failed") and any(
            k in w for k in ("ConnectError", "getaddrinfo", "ConnectTimeout", "ReadTimeout", "RemoteProtocolError", "ConnectionError", "Timeout"))
        if not transient:
            break
        app.logger.warning("transient network error to Gemini, retry %d/3", attempt + 1)
        time.sleep(1.5 * (attempt + 1))
        r = builder.build(slots)
    fallback = not str(r.get("source", "")).startswith("gemini")
    if r.get("warning"):
        app.logger.warning("sentence fallback/warning: %s", r["warning"])
    translation = None
    if lang == "ur" and not fallback:             # translate the VALIDATED English sentence; English stays in `sentence`
        text, terr = translate_to_urdu(_client(), DEFAULT_MODEL, r["sentence"], r["chosen"])
        if text:
            translation = {"lang": "ur", "text": text}
        else:
            app.logger.warning("urdu translation failed: %s", terr)
    return jsonify(sentence=r["sentence"], chosen=r["chosen"], switched=r["switched"],
                   source=r["source"], fallback=fallback, translation=translation)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--host", default="127.0.0.1")
    p.add_argument("--port", type=int, default=8000)
    a = p.parse_args()
    print(f"LLM: {'Gemini ' + DEFAULT_MODEL if _client() is not None else 'OFF (no GEMINI_API_KEY) - every answer will be marked fallback'}")
    app.run(host=a.host, port=a.port, threaded=True)


if __name__ == "__main__":
    main()
