"""
Frame-by-frame replay of the sign-detection + sentence-trigger logic of live_llm.py on pre-extracted landmark
frames, with an injectable clock. The loop body below is a line-for-line copy of live_llm.py lines 120-178
(only the camera / MediaPipe / drawing / threading parts are removed). It is used ONLY to generate golden data
for the Dart port - live_llm.py itself is not modified. The "LLM" is instantaneous here.
"""
from collections import deque
import numpy as np
import sys, os
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))
import sign_pipeline as sp


def replay(frames, aspects, nows, predict, cfg, min_conf=0.20, end_delay=0.25, min_sign=0.3,
           auto_after=3.0, max_signs=8):
    glosses, use_face = cfg["glosses"], cfg["use_face"]
    trim_mode = cfg.get("trim_mode", "hands")
    rest = float(cfg.get("rest_level", sp.REST_LEVEL))
    max_secs = float(cfg.get("max_sign_seconds", 4.0)) * 1.5
    slots, state, events = [], dict(last_sign_t=None), []

    t0 = 0.0
    proc_fps, last_t = 15.0, t0
    pre = deque(maxlen=3)
    segment, signing, active_run, idle_run = [], False, 0, 0

    def build_now(reason, i):
        if not slots:
            return
        todo = [list(s) for s in slots]
        events.append(dict(frame=i, type="build", reason=reason, slots=[[[g, float(c)] for g, c in s] for s in todo]))
        del slots[:len(todo)]

    for i, raw in enumerate(frames):
        aspect = aspects[i]
        now = nows[i]
        ts = (now - t0) * 1000.0
        clock = ts / 1000.0
        dt = now - last_t
        last_t = now
        if dt > 0:
            proc_fps = 0.9 * proc_fps + 0.1 / dt
        fps_now = proc_fps

        active = bool(sp.signing_activity(raw[None], aspect, rest)[0])
        end_frames = max(2, int(round(end_delay * fps_now)))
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
            if len(seg) / fps_now >= min_sign:
                probs = predict(sp.make_sample(seg, aspect, use_face, trim_mode=trim_mode))
                order = np.argsort(probs)[::-1][:3]
                top3 = [(glosses[k], float(probs[k])) for k in order]
                accepted = top3[0][1] >= min_conf
                events.append(dict(frame=i, type="sign", accepted=bool(accepted), seg_len=int(len(seg)),
                                   top3=[[g, c] for g, c in top3]))
                if accepted:
                    slots.append(top3)
                    del slots[:-max_signs]
                    state["last_sign_t"] = clock
            else:
                events.append(dict(frame=i, type="short", seg_len=int(len(seg))))
        if (auto_after > 0 and slots and not signing and state["last_sign_t"] is not None
                and clock - state["last_sign_t"] >= auto_after):
            state["last_sign_t"] = None
            build_now("pause", i)
    if slots:
        build_now("end", len(frames))
    return events
