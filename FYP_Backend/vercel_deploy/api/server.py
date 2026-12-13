"""
WASL sentence server for Vercel (serverless). Same behaviour as FYP_Backend/llm_server.py: it wraps the UNCHANGED
gloss_llm.SentenceBuilder, so the Gemini key stays on the server and the app only sends gloss words + confidences.

Environment variables (set in the Vercel dashboard, never in code):
    GEMINI_API_KEY      required
    GEMINI_MODEL        e.g. gemini-2.5-flash
    WASL_SERVER_TOKEN   optional but recommended: the app must send it as header X-WASL-Token
    WASL_RATE_PER_MIN   optional, default 30 (best effort: each serverless instance counts separately)
"""
from __future__ import annotations

import hmac
import os
import threading
import time
from collections import defaultdict, deque

from flask import Flask, jsonify, request

import gloss_llm                                   # unchanged desktop module
from gloss_config import GLOSSES as _GLOSSES
from gloss_llm import DEFAULT_MODEL, SentenceBuilder
from translate_ur import translate_to_urdu
from llm_tuning import TunedBuilder

GLOSSES = set(_GLOSSES)
MAX_SIGNS = 8
MAX_BODY = 16 * 1024

app = Flask(__name__)
app.config["MAX_CONTENT_LENGTH"] = MAX_BODY

_client_lock = threading.Lock()
_shared_client = None
_client_override = None                            # tests inject a fake Gemini client here


def _client():
    global _shared_client
    if _client_override is not None:
        return _client_override
    with _client_lock:
        if _shared_client is None:
            _shared_client = SentenceBuilder(model=DEFAULT_MODEL)._get_client()
        return _shared_client


def _ip() -> str:
    # behind Vercel's proxy the real client address is the first X-Forwarded-For entry
    if os.environ.get("VERCEL") or os.environ.get("WASL_TRUST_PROXY") == "1":
        xff = request.headers.get("X-Forwarded-For", "")
        if xff:
            return xff.split(",")[0].strip()
    return request.remote_addr or "?"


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
        if len(_hits) > 5000:
            for k in [k for k, v in _hits.items() if not v][:2500]:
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


@app.get("/")
def root():
    return jsonify(service="wasl-sentence-server", ok=True, llm=_client() is not None, model=DEFAULT_MODEL)


@app.get("/healthz")
def healthz():
    return jsonify(ok=True, llm=_client() is not None, model=DEFAULT_MODEL)


@app.post("/v1/sentence")
def sentence():
    token = os.environ.get("WASL_SERVER_TOKEN")
    if token and not hmac.compare_digest(request.headers.get("X-WASL-Token", ""), token):
        return _bad("unauthorized", 401)
    if _rate_limited(_ip()):
        return _bad("rate limited", 429)
    body = request.get_json(silent=True)
    try:
        slots = _parse_slots(body)
    except ValueError as e:
        return _bad(str(e))
    lang = "ur" if isinstance(body, dict) and body.get("lang") == "ur" else "en"   # optional; default English
    t_all = time.perf_counter()
    builder = TunedBuilder(model=DEFAULT_MODEL, client=_client())
    r = builder.build(slots)                       # same prompt, rules, retry and validation as live_llm.py
    for attempt in range(2):                       # transient network errors only (not key/quota/model/rule errors)
        w = str(r.get("warning", ""))
        transient = r.get("source") == "fallback" and w.startswith("LLM call failed") and any(
            k in w for k in ("ConnectError", "getaddrinfo", "ConnectTimeout", "ReadTimeout", "RemoteProtocolError",
                             "ConnectionError", "Timeout"))
        if not transient:
            break
        app.logger.warning("transient network error to Gemini, retry %d/2", attempt + 1)
        time.sleep(1.0 * (attempt + 1))
        r = builder.build(slots)
    fallback = not str(r.get("source", "")).startswith("gemini")
    if r.get("warning"):
        app.logger.warning("sentence fallback/warning: %s", r["warning"])
    english_ms = int((time.perf_counter() - t_all) * 1000)
    translate_ms = None
    translation = None
    if lang == "ur" and not fallback:             # translate the VALIDATED English sentence; English stays in `sentence`
        t_tr = time.perf_counter()
        text, terr = translate_to_urdu(_client(), DEFAULT_MODEL, r["sentence"], r["chosen"])
        translate_ms = int((time.perf_counter() - t_tr) * 1000)
        if text:
            translation = {"lang": "ur", "text": text}
        else:
            app.logger.warning("urdu translation failed: %s", terr)
    timing = {"english_ms": english_ms, "gemini_calls": builder.calls, "gemini_ms": builder.llm_ms,
              "translate_ms": translate_ms, "total_ms": int((time.perf_counter() - t_all) * 1000),
              "model": DEFAULT_MODEL, "thinking": os.environ.get("GEMINI_THINKING") or "default"}
    app.logger.info("timing %s", timing)
    return jsonify(sentence=r["sentence"], chosen=r["chosen"], switched=r["switched"],
                   source=r["source"], fallback=fallback, translation=translation, timing=timing)


# Path-independent fallbacks: depending on how the platform routes a request, Flask can receive an unexpected path
# (for example the rewrite target). Anything that is not one of the exact routes above is answered by method:
# GET -> health report, POST -> sentence. The app only needs "POST something -> sentence".
@app.post("/", defaults={"_p": ""})
@app.post("/<path:_p>")
def post_any(_p):
    return sentence()


@app.get("/<path:_p>")
def get_any(_p):
    return healthz()
