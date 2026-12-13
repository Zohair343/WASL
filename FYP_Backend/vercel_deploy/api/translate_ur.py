"""
English -> Urdu for the finished sentence. This runs AFTER gloss_llm.SentenceBuilder has produced and validated the
English sentence (that logic and its prompt are unchanged); here the validated sentence is only translated.
The translation must be faithful: no added or removed ideas. The answer is checked to be written in Urdu script.
"""
from __future__ import annotations

import json
import re

SYSTEM_INSTRUCTION = """You translate one short English sentence into natural, simple Pakistani Urdu, written in Urdu (Arabic) script.

RULES
1. Translate FAITHFULLY. Do not add, remove or change any idea, person, number, time or object. Do not explain.
2. Keep the sentence type: a question stays a question (use the Urdu question mark ؟), a statement ends with the Urdu full stop (۔).
3. Use everyday words that a Pakistani Sign Language user would know. Prefer common Urdu over formal or Persian-heavy words.
4. Greetings: "assalam-o-alaikum" -> السلام علیکم ; "walaikum-assalam" -> وعلیکم السلام.
5. Names and proper nouns are written in Urdu script too.
6. You also get "signed_words" (the signs the person made). Use them only to pick the right meaning of an ambiguous English word.

Return ONLY JSON: {"urdu": "<the Urdu sentence>"}"""

_URDU = re.compile(r"[؀-ۿݐ-ݿ]")
_LATIN = re.compile(r"[A-Za-z]")


def parse_json(text: str):
    text = (text or "").strip()
    text = re.sub(r"^```(?:json)?\s*|\s*```$", "", text)
    m = re.search(r"\{.*\}", text, flags=re.S)
    return json.loads(m.group(0) if m else text)


def is_valid_urdu(text: str) -> bool:
    """Mostly Urdu script, not empty, not absurdly long."""
    t = (text or "").strip()
    if not t or len(t) > 400:
        return False
    urdu, latin = len(_URDU.findall(t)), len(_LATIN.findall(t))
    return urdu >= 2 and latin <= max(2, urdu // 10)


def translate_to_urdu(client, model: str, english: str, chosen, temperature: float = 0.2, attempts: int = 2):
    """Returns (urdu_text or None, error text or '')."""
    from google.genai import types
    payload = {"english_sentence": english, "signed_words": list(chosen or [])}
    err = ""
    for _ in range(attempts):
        try:
            from llm_tuning import generate        # optional GEMINI_THINKING setting (off by default)
            resp = generate(client, model, json.dumps(payload, ensure_ascii=False),
                            dict(system_instruction=SYSTEM_INSTRUCTION, temperature=temperature,
                                 response_mime_type="application/json"))
            text = str(parse_json(resp.text or "").get("urdu", "")).strip()
            if is_valid_urdu(text):
                return text, ""
            err = "answer was not Urdu script"
        except Exception as e:                    # network, quota, bad JSON ...
            err = f"{type(e).__name__}: {str(e)[:160]}"
    return None, err
