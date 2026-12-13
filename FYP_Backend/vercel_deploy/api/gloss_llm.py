"""
Gloss -> English sentence with Gemini, under strict rules.

Input: one "slot" per recognised sign, each with the model's top-3 candidate glosses and
their confidences, in signing order. Rules given to Gemini AND checked in code:
  1. Exactly one gloss per slot, chosen ONLY from that slot's 3 candidates.
  2. Prefer the highest-confidence candidate; switch to the 2nd/3rd only if the top one
     clearly makes no sense in the context of the other signs.
  3. Sign language has no articles, prepositions, conjunctions or helping verbs, so these
     MAY be added (plus word order, pronoun case and verb tense/inflection) to make
     natural English. No new content words (nouns, verbs, adjectives, adverbs) may be added.
If the API key is missing, the call fails, or the answer breaks the rules twice, the
script falls back to the top-1 glosses joined together, and reports that.

API key: set the environment variable GEMINI_API_KEY (never put the key in the code):
    PowerShell, this window only:   $env:GEMINI_API_KEY = "your-key"
    PowerShell, permanently:        setx GEMINI_API_KEY "your-key"     (open a NEW window after)

Try it without a camera:
    python gloss_llm.py --demo
    python gloss_llm.py --slots "you:0.62,friend:0.20,fine:0.10 ; name:0.55,price:0.25,now:0.10 ; what:0.70,why:0.20,who:0.05"
    python gloss_llm.py --list-models
Only the gloss words and confidences are sent to Google - no video or images.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
from pathlib import Path

# Read GEMINI_API_KEY (and optional GEMINI_MODEL) from a .env file next to this script.
# No extra package needed. Handles Notepad's hidden BOM, quotes, spaces and "export KEY=...".
ENV_FILE = Path(__file__).resolve().parent / ".env"


def load_env_file(path: Path = ENV_FILE):
    found = []
    if not path.exists():
        return found
    for line in path.read_text(encoding="utf-8-sig", errors="replace").splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        k, v = line.split("=", 1)
        k = k.replace("export ", "").strip().lstrip("﻿")
        v = v.strip().strip('"').strip("'").strip()
        if k and v:
            found.append(k)
            os.environ.setdefault(k, v)          # a real environment variable wins over .env
    return found


ENV_KEYS_FOUND = load_env_file()


def explain_missing_key() -> str:
    """Tell the user exactly why no key was found."""
    folder = ENV_FILE.parent
    if ENV_FILE.exists():
        if "GEMINI_API_KEY" in ENV_KEYS_FOUND:
            return "GEMINI_API_KEY in .env is empty"
        names = ", ".join(ENV_KEYS_FOUND) or "no KEY=VALUE lines"
        return f".env found but it has no GEMINI_API_KEY line (found: {names})"
    for wrong in (".env.txt", "env", "env.txt", ".env.env"):
        if (folder / wrong).exists():
            return f"found '{wrong}' instead of '.env' in {folder} - rename it to exactly .env"
    return f"no .env file in {folder} and GEMINI_API_KEY is not set"

DEFAULT_MODEL = os.environ.get("GEMINI_MODEL", "gemini-2.5-flash")   # change with --model / GEMINI_MODEL

# Readable meaning for glosses whose label is not plain English
GLOSS_TEXT = {
    "no": "no / do not", "no_do_not": "no / do not", "I": "I", "thank_you": "thank you",
    "police_station": "police station",
    "assalam_o_alaikum": "assalam-o-alaikum (greeting: peace be upon you)",
    "walaikum_assalam": "walaikum-assalam (reply to the greeting: and upon you be peace)",
}

# Accepted surface forms when checking that the sentence really contains the chosen sign.
# Regular forms (eat -> eating, like -> likes) are matched by prefix automatically.
WORD_FORMS = {
    "I": ["i", "me", "my", "mine", "i'm", "myself"],
    "you": ["you", "your", "yours", "you're"],
    "no": ["no", "not", "don't", "dont", "doesn't", "never", "n't"],
    "no_do_not": ["no", "not", "don't", "dont", "doesn't", "never", "n't"],
    "go": ["go", "goes", "going", "went", "gone"],
    "see": ["see", "sees", "seeing", "saw", "seen"],
    "give": ["give", "gives", "giving", "gave", "given"],
    "come": ["come", "comes", "coming", "came"],
    "eat": ["eat", "eats", "eating", "ate", "eaten"],
    "drink": ["drink", "drinks", "drinking", "drank", "drunk"],
    "understand": ["understand", "understands", "understanding", "understood"],
    "mother": ["mother", "mom", "mum", "mama", "ammi"],
    "goodbye": ["goodbye", "bye"],
    "thank_you": ["thank", "thanks"],
    "police_station": ["police"],
    "assalam_o_alaikum": ["assalam", "assalamu", "salaam", "salam", "peace"],
    "walaikum_assalam": ["walaikum", "wa", "peace"],
    "good": ["good", "well", "better", "best"],
}

SYSTEM_INSTRUCTION = """You turn Pakistan Sign Language (PSL) gloss sequences into ONE short, natural English sentence.

You receive the signs in the order they were signed. For each sign ("slot") a recogniser gives up to 3 candidate glosses with confidence scores (higher = more likely).

STRICT RULES
1. Choose exactly ONE gloss for EVERY slot, and only from that slot's candidates. Never invent, drop, or merge signs.
2. Prefer the highest-confidence candidate. Choose the 2nd or 3rd candidate ONLY if the highest one clearly makes no sense together with the other signs. Low confidence alone is not a reason to switch.
3. Sign language has no articles, prepositions, conjunctions or helping verbs. You MAY add these (a, an, the, to, at, in, of, and, or, but, is, am, are, was, do, does, did, will, can, have...), change word order to correct English, change pronoun case (I -> me/my), and change verb tense or form (go -> going/went).
4. You must NOT add any other content words: no new nouns, main verbs, adjectives, adverbs, names or ideas that are not among the chosen glosses.
5. Greetings (assalam-o-alaikum, walaikum-assalam) may be written as they are.
6. If the signs form a question (what, why, who, where, when, how), write a question.

Return ONLY JSON:
{"chosen": ["<gloss for slot 1>", "<gloss for slot 2>", ...],
 "switched": [{"slot": <number>, "from": "<top gloss>", "to": "<chosen gloss>", "reason": "<short reason>"}],
 "sentence": "<the English sentence>"}"""


def readable(gloss: str) -> str:
    return GLOSS_TEXT.get(gloss, gloss.replace("_", " "))


def _tokens(text: str):
    return re.findall(r"[a-z']+", text.lower())


def gloss_in_sentence(gloss: str, sentence: str) -> bool:
    toks = _tokens(sentence)
    forms = WORD_FORMS.get(gloss) or [w.lower() for w in gloss.split("_")]
    for f in forms:
        stem = f if len(f) <= 4 else f[:max(4, len(f) - 2)]
        if any(t == f or (len(f) > 3 and t.startswith(stem)) or (f == "n't" and t.endswith("n't")) for t in toks):
            return True
    return False


def fallback_sentence(glosses) -> str:
    words = " ".join(readable(g).split(" (")[0] for g in glosses).strip()
    return (words[:1].upper() + words[1:] + ".") if words else ""


def _parse_json(text: str):
    text = text.strip()
    text = re.sub(r"^```(?:json)?\s*|\s*```$", "", text)
    m = re.search(r"\{.*\}", text, flags=re.S)
    return json.loads(m.group(0) if m else text)


class SentenceBuilder:
    def __init__(self, api_key: str | None = None, model: str = DEFAULT_MODEL, temperature: float = 0.2,
                 client=None):
        self.model = model
        self.temperature = temperature
        self.api_key = api_key or os.environ.get("GEMINI_API_KEY") or os.environ.get("GOOGLE_API_KEY")
        self._client = client            # tests can inject a fake client
        self.last_error = None

    def _get_client(self):
        if self._client is None and self.api_key:
            from google import genai
            self._client = genai.Client(api_key=self.api_key)
        return self._client

    def _ask(self, payload: dict, extra: str = "") -> str:
        from google.genai import types
        client = self._get_client()
        cfg = types.GenerateContentConfig(system_instruction=SYSTEM_INSTRUCTION, temperature=self.temperature,
                                          response_mime_type="application/json")
        resp = client.models.generate_content(model=self.model, contents=json.dumps(payload) + extra, config=cfg)
        return resp.text or ""

    def build(self, slots):
        """
        slots: list (signing order) of lists [(gloss, confidence), ...] - top-3, highest first.
        Returns dict(sentence, chosen, switched, source, warning).
        """
        slots = [sorted(s, key=lambda gc: -gc[1])[:3] for s in slots if s]
        top1 = [s[0][0] for s in slots]
        result = dict(sentence=fallback_sentence(top1), chosen=top1, switched=[], source="fallback", warning="")
        if not slots:
            result["warning"] = "no signs"
            return result
        if self._get_client() is None:
            result["warning"] = f"No Gemini key ({explain_missing_key()}) - showing the recognised signs without the LLM"
            return result

        payload = {"slots": [{"slot": i + 1, "candidates": [
            {"gloss": g, "meaning": readable(g), "confidence": round(float(c), 3)} for g, c in s]}
            for i, s in enumerate(slots)]}
        extra = ""
        for attempt in range(2):
            try:
                data = _parse_json(self._ask(payload, extra))
            except Exception as e:                    # network, quota, wrong model name, bad JSON ...
                self.last_error = f"{type(e).__name__}: {str(e)[:200]}"
                result["warning"] = f"LLM call failed ({self.last_error})"
                return result
            chosen = list(data.get("chosen") or [])
            sentence = str(data.get("sentence") or "").strip()
            problems = []
            if len(chosen) != len(slots):
                problems.append(f"expected {len(slots)} chosen glosses, got {len(chosen)}")
                chosen = (chosen + top1)[:len(slots)]
            fixed = []
            for i, (g, s) in enumerate(zip(chosen, slots)):
                allowed = [c[0] for c in s]
                if g not in allowed:                   # never accept a gloss the recogniser did not offer
                    problems.append(f"slot {i + 1}: '{g}' is not a candidate")
                    g = allowed[0]
                fixed.append(g)
            missing = [g for g in fixed if not gloss_in_sentence(g, sentence)]
            if missing:
                problems.append(f"sentence does not contain: {', '.join(missing)}")
            if not problems and sentence:
                switched = [dict(slot=i + 1, frm=top1[i], to=g) for i, g in enumerate(fixed) if g != top1[i]]
                reasons = {int(d.get("slot", 0)): d.get("reason", "") for d in data.get("switched") or []
                           if isinstance(d, dict)}
                for d in switched:
                    d["reason"] = reasons.get(d["slot"], "")
                return dict(sentence=sentence, chosen=fixed, switched=switched, source=f"gemini:{self.model}",
                            warning="")
            extra = ("\n\nYour previous answer broke the rules: " + "; ".join(problems) +
                     ". Answer again following ALL rules.")
        result["warning"] = "LLM answer broke the rules twice (" + "; ".join(problems) + ") - using top-1 signs"
        return result


def parse_slots(text: str):
    """'you:0.62,friend:0.2,fine:0.1 ; name:0.55,price:0.25' -> [[(gloss, conf), ...], ...]"""
    slots = []
    for part in text.split(";"):
        cands = []
        for item in part.split(","):
            if ":" in item:
                g, c = item.rsplit(":", 1)
                cands.append((g.strip(), float(c)))
        if cands:
            slots.append(cands)
    return slots


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--slots", help='e.g. "you:0.6,friend:0.3,fine:0.1 ; what:0.7,why:0.2,who:0.1"')
    p.add_argument("--demo", action="store_true")
    p.add_argument("--model", default=DEFAULT_MODEL)
    p.add_argument("--list-models", action="store_true", help="show the Gemini models your key can use")
    a = p.parse_args(argv)
    b = SentenceBuilder(model=a.model)
    if a.list_models:
        c = b._get_client()
        if c is None:
            sys.exit("Set GEMINI_API_KEY first.")
        for m in c.models.list():
            acts = getattr(m, "supported_actions", None) or []
            if not acts or "generateContent" in acts:
                print(m.name)
        return
    if a.demo:
        examples = [
            [[("I", 0.71), ("you", 0.15), ("like", 0.05)], [("hungry", 0.48), ("happy", 0.30), ("hurt", 0.10)]],
            [[("you", 0.55), ("I", 0.30), ("friend", 0.05)], [("name", 0.62), ("price", 0.20), ("now", 0.08)],
             [("what", 0.66), ("why", 0.20), ("who", 0.08)]],
            [[("mother", 0.40), ("friend", 0.35), ("home", 0.10)], [("sick", 0.38), ("good", 0.36), ("sad", 0.12)],
             [("hospital", 0.45), ("home", 0.30), ("help", 0.15)], [("water", 0.50), ("go", 0.35), ("now", 0.10)]],
        ]
    elif a.slots:
        examples = [parse_slots(a.slots)]
    else:
        p.print_help()
        return
    for slots in examples:
        r = b.build(slots)
        print("signs :", " | ".join(", ".join(f"{g} {c:.2f}" for g, c in s) for s in slots))
        print("chosen:", " ".join(r["chosen"]), " (source:", r["source"] + ")")
        for d in r["switched"]:
            print(f"   slot {d['slot']}: {d['frm']} -> {d['to']}  {d.get('reason', '')}")
        if r["warning"]:
            print("   NOTE:", r["warning"])
        print("=>", r["sentence"], "\n")


if __name__ == "__main__":
    main()
