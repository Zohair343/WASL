"""
Live sign recognition + Gemini sentence building (demo).

Uses your existing sign_pipeline.py and trained model (models\\sign_model.keras) unchanged.
For every sign it keeps the model's TOP-3 glosses with confidences. When you pause (or press G),
the collected signs are sent to Gemini (gloss_llm.py), which builds one English sentence:
top-1 gloss preferred, 2nd/3rd only if the top one makes no sense; only function words added.

    $env:GEMINI_API_KEY = "your-key"            # PowerShell, this window only
    python live_llm.py                          # webcam
    python live_llm.py --source test.mp4        # a video file instead of the webcam

Keys:  G / SPACE = build sentence now    C = clear    Q = quit
Without a key it still runs and shows the top-1 signs joined together.
"""

from __future__ import annotations

import argparse
import sys
import threading
import time
from collections import deque
from pathlib import Path

import cv2
import numpy as np

try:
    import sign_pipeline as sp
except ImportError:
    sys.exit("Put live_llm.py in the same folder as sign_pipeline.py")
for _name in ("load_trained", "make_fast_predict", "HolisticExtractor", "CameraReader", "resize_frame",
              "draw_raw", "signing_activity", "make_sample", "pick_backend", "REST_LEVEL", "MODEL_DIR"):
    if not hasattr(sp, _name):
        sys.exit(f"sign_pipeline.py is not the expected version (missing '{_name}').")

from gloss_llm import DEFAULT_MODEL, SentenceBuilder


def wrap(text, width=60):
    words, lines, cur = text.split(), [], ""
    for w in words:
        if len(cur) + len(w) + 1 > width:
            lines.append(cur)
            cur = w
        else:
            cur = (cur + " " + w).strip()
    return lines + ([cur] if cur else [])


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--model-dir", type=Path, default=sp.MODEL_DIR)
    p.add_argument("--source", default="0", help="camera index or video file")
    p.add_argument("--min-conf", type=float, default=0.20,
                   help="ignore a sign whose top-1 confidence is below this (the LLM can still fix low ones)")
    p.add_argument("--end-delay", type=float, default=0.25, help="seconds with hands lowered = sign finished")
    p.add_argument("--min-sign", type=float, default=0.3)
    p.add_argument("--auto-after", type=float, default=3.0,
                   help="build the sentence automatically after this many seconds without a new sign (0 = off)")
    p.add_argument("--max-signs", type=int, default=8)
    p.add_argument("--hand-confidence", type=float, default=0.5)
    p.add_argument("--gemini-model", default=DEFAULT_MODEL)
    p.add_argument("--no-mirror", dest="mirror", action="store_false")
    p.add_argument("--no-display", action="store_true")
    a = p.parse_args(argv)

    model, cfg = sp.load_trained(a.model_dir)
    glosses, use_face = cfg["glosses"], cfg["use_face"]
    trim_mode = cfg.get("trim_mode", "hands")
    rest = float(cfg.get("rest_level", sp.REST_LEVEL))
    max_secs = float(cfg.get("max_sign_seconds", 4.0)) * 1.5
    backend = sp.pick_backend()
    predict = sp.make_fast_predict(model)
    predict(np.zeros((cfg["seq_len"], cfg["feature_dim"]), np.float32))

    builder = SentenceBuilder(model=a.gemini_model)
    print(f"LLM: {'Gemini ' + a.gemini_model if builder.api_key else 'OFF (GEMINI_API_KEY not set)'}")
    print("Raise hands -> sign -> lower hands. Pause (or press G) to build the sentence. C = clear, Q = quit")

    is_file = not str(a.source).isdigit()
    cap = cv2.VideoCapture(a.source if is_file else int(a.source))
    if not cap.isOpened():
        sys.exit(f"Cannot open video source {a.source}")
    if not is_file:
        cap.set(cv2.CAP_PROP_BUFFERSIZE, 1)
    src_fps = cap.get(cv2.CAP_PROP_FPS) or 30.0
    src_fps = src_fps if 1 <= src_fps <= 240 else 30.0
    reader = None if is_file else sp.CameraReader(cap)
    ex = sp.HolisticExtractor(backend, hand_conf=a.hand_confidence, keep_face=True)

    slots = []                      # [[(gloss, conf) x3], ...] in signing order
    state = dict(sentence="", note="", busy=False, last_sign_t=None)
    lock = threading.Lock()

    def build_now(reason):
        with lock:
            if state["busy"] or not slots:
                return
            todo = [list(s) for s in slots]
            state["busy"] = True
            state["note"] = f"building sentence ({reason})..."

        def work():
            r = builder.build(todo)
            with lock:
                state["sentence"] = r["sentence"]
                sw = "; ".join(f"slot {d['slot']}: {d['frm']}->{d['to']}" for d in r["switched"])
                state["note"] = (r["warning"] or f"by {r['source']}") + (f" | {sw}" if sw else "")
                state["busy"] = False
                del slots[:len(todo)]          # keep signs made while Gemini was answering
            print(f"\nSIGNS : {' | '.join(', '.join(f'{g} {c:.2f}' for g, c in s) for s in todo)}")
            print(f"CHOSEN: {' '.join(r['chosen'])}   ({r['source']})")
            if r["warning"]:
                print(f"NOTE  : {r['warning']}")
            print(f"SENTENCE: {r['sentence']}\n")
        threading.Thread(target=work, daemon=True).start()

    t0 = time.perf_counter()
    proc_fps, last_t = 15.0, t0
    pre = deque(maxlen=3)
    segment, signing, active_run, idle_run = [], False, 0, 0
    frame_i, last_top3 = 0, []
    try:
        while True:
            ok, frame = reader.read() if reader else cap.read()
            if not ok or frame is None:
                break
            frame = sp.resize_frame(frame)
            aspect = frame.shape[1] / frame.shape[0]
            now = time.perf_counter()
            ts = frame_i * 1000.0 / src_fps if is_file else (now - t0) * 1000.0
            clock = ts / 1000.0
            raw = ex.process(frame, ts)
            frame_i += 1
            dt = now - last_t
            last_t = now
            if dt > 0:
                proc_fps = 0.9 * proc_fps + 0.1 / dt
            fps_now = src_fps if is_file else proc_fps

            # --- same sign start/end logic as sign_pipeline.py live mode
            active = bool(sp.signing_activity(raw[None], aspect, rest)[0])
            end_frames = max(2, int(round(a.end_delay * fps_now)))
            finish = False
            if not signing:
                pre.append(raw)
                active_run = active_run + 1 if active else 0
                if active_run >= 2:
                    signing, segment, idle_run = True, list(pre), 0
            else:
                segment.append(raw)
                idle_run = 0 if active else idle_run + 1
                if idle_run >= end_frames or len(segment) > max_secs * fps_now:
                    finish = True
            if finish:
                seg = np.stack(segment[:len(segment) - idle_run] if idle_run < len(segment) else segment)
                signing, active_run, segment, pre = False, 0, [], deque(maxlen=3)
                if len(seg) / fps_now >= a.min_sign:
                    probs = predict(sp.make_sample(seg, aspect, use_face, trim_mode=trim_mode))
                    order = np.argsort(probs)[::-1][:3]
                    top3 = [(glosses[i], float(probs[i])) for i in order]
                    last_top3 = top3
                    if top3[0][1] >= a.min_conf:
                        with lock:
                            slots.append(top3)
                            del slots[:-a.max_signs]
                        state["last_sign_t"] = clock
                        print("sign:", ", ".join(f"{g} {c:.2f}" for g, c in top3))
                    else:
                        print("ignored (low confidence):", ", ".join(f"{g} {c:.2f}" for g, c in top3))

            # --- automatic sentence after a pause
            if (a.auto_after > 0 and slots and not signing and state["last_sign_t"] is not None
                    and clock - state["last_sign_t"] >= a.auto_after):
                state["last_sign_t"] = None
                build_now("pause")

            if a.no_display:
                continue
            image = frame.copy()
            sp.draw_raw(image, raw, ex.face_xy)
            if a.mirror:
                image = cv2.flip(image, 1)
            h, w = image.shape[:2]
            with lock:
                gl = "  |  ".join(s[0][0] for s in slots)
                sentence, note = state["sentence"], state["note"]
            cv2.rectangle(image, (0, 0), (w, 34), (60, 60, 60), -1)
            cv2.putText(image, f"signs: {gl}", (5, 23), cv2.FONT_HERSHEY_SIMPLEX, 0.6, (255, 255, 255), 2, cv2.LINE_AA)
            for k, (g, c) in enumerate(last_top3):
                y0 = 42 + k * 26
                cv2.rectangle(image, (0, y0), (int(c * 200), y0 + 20), (16, 117, 245), -1)
                cv2.putText(image, f"{g} {c:.2f}", (5, y0 + 15), cv2.FONT_HERSHEY_SIMPLEX, 0.5,
                            (255, 255, 255), 1, cv2.LINE_AA)
            lines = wrap(sentence, 48)[:3]
            box_top = h - 30 - 28 * len(lines)
            cv2.rectangle(image, (0, box_top), (w, h), (245, 117, 16), -1)
            for k, line in enumerate(lines):
                cv2.putText(image, line, (8, box_top + 24 + 28 * k), cv2.FONT_HERSHEY_SIMPLEX, 0.75,
                            (255, 255, 255), 2, cv2.LINE_AA)
            cv2.putText(image, note[:80], (8, h - 8), cv2.FONT_HERSHEY_SIMPLEX, 0.45, (255, 255, 255), 1, cv2.LINE_AA)
            cv2.circle(image, (w - 20, 52), 10, (0, 200, 0) if signing else (160, 160, 160), -1)
            cv2.imshow("Sign -> sentence (G = build, C = clear, Q = quit)", image)
            key = cv2.waitKey(1) & 0xFF
            if key == ord("q"):
                break
            if key in (ord("g"), 32):
                build_now("key")
            if key == ord("c"):
                with lock:
                    slots.clear()
                    state.update(sentence="", note="")
                last_top3 = []
    except KeyboardInterrupt:
        print("\nStopped.")
    finally:
        if reader:
            reader.stop()
        ex.close()
        cap.release()
        if not a.no_display:
            cv2.destroyAllWindows()
    if slots and not state["busy"]:          # video ended with signs still waiting
        build_now("end")
    for _ in range(300):                     # wait up to 30 s for a running LLM call
        if not state["busy"]:
            break
        time.sleep(0.1)


if __name__ == "__main__":
    main()
