"""
Optional latency tuning for the Gemini calls, WITHOUT touching gloss_llm.py (prompt, rules, validation and retry stay
exactly as in the desktop code). Everything here is OFF by default: with GEMINI_THINKING unset, TunedBuilder sends the
same request as SentenceBuilder._ask.

    GEMINI_THINKING   unset   -> unchanged behaviour
                      off | 0 -> thinking_budget = 0          (Gemini 2.5 style models)
                      <int>   -> thinking_budget = that number
                      minimal | low | medium | high -> thinking_level = that   (Gemini 3 style models)

If the API rejects the setting (model does not support it), the call is repeated once WITHOUT it and the setting is
skipped for the rest of this server instance, so a wrong value can never break sentence building.
"""
from __future__ import annotations

import json
import os
import time

from gloss_llm import SYSTEM_INSTRUCTION, SentenceBuilder

_LEVELS = {"minimal", "low", "medium", "high"}
_rejected = False                                   # set when the API says the thinking setting is not accepted


def thinking_config():
    """The ThinkingConfig for GEMINI_THINKING, or None (unset / invalid / already rejected)."""
    raw = (os.environ.get("GEMINI_THINKING") or "").strip().lower()
    if not raw or _rejected:
        return None
    from google.genai import types
    fields = types.ThinkingConfig.model_fields
    try:
        if raw in ("off", "0", "none"):
            return types.ThinkingConfig(thinking_budget=0)
        if raw in _LEVELS and "thinking_level" in fields:
            return types.ThinkingConfig(thinking_level=raw)
        if raw.lstrip("-").isdigit():
            return types.ThinkingConfig(thinking_budget=int(raw))
    except Exception:                               # unknown value for this SDK version
        return None
    return None


def generate(client, model, contents, config_kwargs):
    """client.models.generate_content with the optional thinking config; retried without it if rejected."""
    global _rejected
    from google.genai import types
    tc = thinking_config()
    if tc is not None:
        try:
            return client.models.generate_content(model=model, contents=contents,
                                                  config=types.GenerateContentConfig(thinking_config=tc, **config_kwargs))
        except Exception as e:
            msg = str(e).lower()
            if any(k in msg for k in ("thinking", "invalid_argument", "400")):    # not accepted by this model
                _rejected = True
            else:
                raise                               # network / quota / key errors are not about thinking
    return client.models.generate_content(model=model, contents=contents, config=types.GenerateContentConfig(**config_kwargs))


class TunedBuilder(SentenceBuilder):
    """SentenceBuilder whose Gemini call can use the thinking setting and reports how long the calls took."""

    def __init__(self, *a, **k):
        super().__init__(*a, **k)
        self.calls = 0
        self.llm_ms = 0

    def _ask(self, payload: dict, extra: str = "") -> str:
        t = time.perf_counter()
        try:
            resp = generate(self._get_client(), self.model, json.dumps(payload) + extra,
                            dict(system_instruction=SYSTEM_INSTRUCTION, temperature=self.temperature,
                                 response_mime_type="application/json"))
            return resp.text or ""
        finally:
            self.calls += 1
            self.llm_ms += int((time.perf_counter() - t) * 1000)
