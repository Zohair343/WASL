"""Offline tests for llm_server.py using an injected fake Gemini client (no key / network needed)."""
import json, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import llm_server
from gloss_llm import SentenceBuilder


class Resp:
    def __init__(self, t): self.text = t


class Models:
    def __init__(self, fn): self.fn, self.calls = fn, []
    def generate_content(self, model, contents, config):
        self.calls.append((model, contents, config)); return Resp(self.fn(contents))


class Fake:
    def __init__(self, fn): self.models = Models(fn)


def run():
    c = llm_server.app.test_client()
    slots = [[{"gloss": "I", "confidence": .71}, {"gloss": "you", "confidence": .15}, {"gloss": "like", "confidence": .05}],
             [{"gloss": "hungry", "confidence": .48}, {"gloss": "happy", "confidence": .30}, {"gloss": "hurt", "confidence": .10}]]
    # 1) good LLM answer is passed through
    llm_server._client_override = Fake(lambda _: json.dumps({"chosen": ["I", "hungry"], "switched": [], "sentence": "I am hungry."}))
    r = c.post("/v1/sentence", json={"slots": slots}); j = r.get_json()
    assert r.status_code == 200 and j["sentence"] == "I am hungry." and j["fallback"] is False, j
    sent = json.loads(llm_server._client_override.models.calls[0][1])           # request equals what live_llm sends
    exp = {"slots": [{"slot": 1, "candidates": [{"gloss": "I", "meaning": "I", "confidence": .71}, {"gloss": "you", "meaning": "you", "confidence": .15}, {"gloss": "like", "meaning": "like", "confidence": .05}]},
                     {"slot": 2, "candidates": [{"gloss": "hungry", "meaning": "hungry", "confidence": .48}, {"gloss": "happy", "meaning": "happy", "confidence": .30}, {"gloss": "hurt", "meaning": "hurt", "confidence": .10}]}]}
    assert sent == exp, sent
    # identical to calling the unchanged desktop builder directly
    d = SentenceBuilder(client=Fake(lambda _: json.dumps({"chosen": ["I", "hungry"], "switched": [], "sentence": "I am hungry."}))).build(
        [[(x["gloss"], x["confidence"]) for x in s] for s in slots])
    assert d["sentence"] == j["sentence"] and d["chosen"] == j["chosen"]
    # 2) LLM breaks the rules twice -> marked fallback (top-1 glosses), client must not show it
    llm_server._client_override = Fake(lambda _: json.dumps({"chosen": ["I", "hungry"], "switched": [], "sentence": "Hello there."}))
    j = c.post("/v1/sentence", json={"slots": slots}).get_json()
    assert j["fallback"] is True and j["source"] == "fallback", j
    assert len(llm_server._client_override.models.calls) == 2                    # retried once like desktop
    # 3) API failure -> fallback, no exception text leaked
    def boom(_): raise RuntimeError("secret-looking detail")
    llm_server._client_override = Fake(boom)
    j = c.post("/v1/sentence", json={"slots": slots}).get_json()
    assert j["fallback"] is True and "secret" not in json.dumps(j)
    # 4) validation
    llm_server._client_override = Fake(lambda _: "{}")
    for bad in ({}, {"slots": []}, {"slots": [[{"gloss": "zzz", "confidence": .5}]]},
                {"slots": [[{"gloss": "I", "confidence": 3}]]}, {"slots": [[{"gloss": "I", "confidence": .5}]] * 9}):
        assert c.post("/v1/sentence", json=bad).status_code == 400, bad
    # 5) token
    import os
    os.environ["WASL_SERVER_TOKEN"] = "t0k"
    assert c.post("/v1/sentence", json={"slots": slots}).status_code == 401
    assert c.post("/v1/sentence", json={"slots": slots}, headers={"X-WASL-Token": "t0k"}).status_code == 200
    del os.environ["WASL_SERVER_TOKEN"]
    # 6) no key at all -> fallback
    llm_server._client_override = None; llm_server._shared_client = None
    for k in ("GEMINI_API_KEY", "GOOGLE_API_KEY"): os.environ.pop(k, None)
    j = c.post("/v1/sentence", json={"slots": slots}).get_json()
    assert j["fallback"] is True
    print("llm_server tests passed")

run()
