"""
Generate golden test data for the Dart port from the ORIGINAL Python code:

  python mobile_export/make_golden.py --out ../wasl_flutter/test/golden/recognition_golden.json

Contents
  features : raw landmark segments -> sign_pipeline.make_sample() features, signing_activity(), fill_hand_gaps,
             trim_to_signing, plus the Keras model's output probabilities for those features
  streams  : long synthetic landmark streams with per-frame clock -> exact event log of the live_llm.py logic
  model    : random tensors -> Keras probabilities (also checked against the ONNX export)
Landmarks are synthetic but built from a REAL MediaPipe holistic frame (data/base_frame_raw.json), with hands
raised/lowered, drop-outs, jitter and missing-pose frames, so every branch of the segmentation logic is hit.
"""
import argparse
import base64
import json
import os
import sys
import zlib
from pathlib import Path

os.environ.setdefault("TF_CPP_MIN_LOG_LEVEL", "3")
import numpy as np

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(HERE))
import sign_pipeline as sp  # noqa: E402
from live_logic_reference import replay  # noqa: E402


def enc(a):
    a = np.ascontiguousarray(a, dtype="<f4")
    return dict(shape=list(a.shape), z=base64.b64encode(zlib.compress(a.tobytes(), 6)).decode())


def enc8(a):
    a = np.ascontiguousarray(a, dtype=np.uint8)
    return dict(shape=list(a.shape), dtype="u1", z=base64.b64encode(zlib.compress(a.tobytes(), 6)).decode())


def make_stream(base, rng, n_frames, plan):
    """plan: list of (kind, n_frames) with kind in idle|sign|signdrop|nopose."""
    cfg = json.loads((ROOT / "models" / "config.json").read_text())
    pose = base[sp.POSE_SL].reshape(33, 4)
    sh_y = (pose[11, 1] + pose[12, 1]) / 2
    sw = float(np.linalg.norm(pose[11, :2] - pose[12, :2]) * 1.0)
    frames = []
    ph = rng.uniform(0, 6.28, 6)
    hand_noise = np.zeros((2, 21, 3), np.float32)
    for kind, n in plan:
        for k in range(n):
            f = base.copy()
            f[sp.POSE_SL] = (pose + rng.normal(0, 0.002, pose.shape) * np.array([1, 1, 1, 0])).ravel()
            t = len(frames) / 15.0
            for h, sl in enumerate((sp.LH_SL, sp.RH_SL)):
                hand = f[sl].reshape(21, 3).copy()
                if not np.any(hand):
                    hand = base[sp.LH_SL].reshape(21, 3).copy() + np.array([0.25 * (1 if h else -1), 0, 0])
                hand_noise[h] += rng.normal(0, 0.004, (21, 3)).astype(np.float32)
                hand_noise[h] *= 0.95
                hand = hand + hand_noise[h]
                if kind == "ramp":                                              # wrist sinks across the rest line
                    frac = k / max(1, n - 1)
                    hand[:, 0] += 0.05 * np.sin(2 * np.pi * 0.8 * t + ph[h])
                    hand[:, 1] += (sh_y + 0.25 * sw + frac * (1.0 * sw + 0.35)) - hand[0, 1]
                elif kind in ("sign", "signdrop", "long"):
                    hand[:, 0] += 0.08 * np.sin(2 * np.pi * (0.7 + 0.2 * h) * t + ph[h])
                    hand[:, 1] += 0.07 * np.sin(2 * np.pi * (0.9 + 0.1 * h) * t + ph[h + 2])
                    hand[:, 1] -= max(0.0, hand[0, 1] - (sh_y + 0.25 * sw))     # keep wrist raised
                else:
                    hand[:, 1] += (sh_y + 1.25 * sw + 0.35) - hand[0, 1]        # below the rest line
                f[sl] = hand.ravel()
            if kind == "signdrop" and rng.random() < 0.25:
                f[sp.LH_SL] = 0.0
            if kind == "signdrop" and rng.random() < 0.15:
                f[sp.RH_SL] = 0.0
            if kind == "nopose":
                f[sp.POSE_SL] = 0.0
            frames.append(f.astype(np.float32))
    return np.stack(frames)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", type=Path, required=True)
    a = ap.parse_args()
    import keras
    model = keras.models.load_model(str(ROOT / "models" / "sign_model.keras"), compile=False)
    cfg = json.loads((ROOT / "models" / "config.json").read_text())
    base = np.array(json.loads((HERE / "data" / "base_frame_raw.json").read_text())["raw"], np.float32)
    rng = np.random.default_rng(1234)
    predict = lambda x: model(x[None], training=False).numpy()[0]

    # ---------------- features cases
    plans = [
        [("idle", 5), ("sign", 40), ("idle", 6)],
        [("idle", 2), ("sign", 12), ("idle", 2)],
        [("sign", 70)],
        [("idle", 8), ("signdrop", 55), ("idle", 4)],
        [("signdrop", 33), ("nopose", 3), ("signdrop", 20)],
        [("idle", 3), ("sign", 9), ("idle", 20)],
        [("sign", 100), ("idle", 3)],
        [("idle", 12)],                                  # never active -> fallback branches
        [("nopose", 25)],
        [("signdrop", 30)],
    ]
    plans += [[("idle", 4), ("ramp", 60)], [("ramp", 45), ("idle", 3)], [("sign", 90)], [("sign", 90)]]
    gap_cases = {10: None, 11: None, 12: [(8, 4, "L"), (20, 6, "L"), (34, 7, "L"), (48, 3, "R"), (60, 5, "R"), (70, 6, "R")],
                 13: [(6, 12, "L"), (30, 1, "L"), (31, 1, "L"), (40, 2, "R"), (41, 8, "R")]}
    cases = []
    for ci, plan in enumerate(plans):
        raw = make_stream(base, rng, 0, plan)
        for start, ln, side in (gap_cases.get(ci) or []):
            raw[start:start + ln, sp.LH_SL if side == "L" else sp.RH_SL] = 0.0
        aspect = [0.75, 1.3333333, 0.5625, 0.75, 1.0][ci % 5]
        act = sp.signing_activity(raw, aspect, cfg["rest_level"])
        filled = sp.fill_hand_gaps(raw)
        trimmed = sp.trim_to_signing(filled, aspect, "activity")
        feat = sp.make_sample(raw, aspect, False, trim_mode="activity")
        probs = predict(feat)
        cases.append(dict(aspect=aspect, raw=enc(raw), activity=[bool(v) for v in act], filled=enc(filled),
                          trimmed_len=int(len(trimmed)), features=enc(feat), probs=enc(probs)))

    # ---------------- stream cases (live_llm logic)
    streams = []
    stream_plans = [
        (0.75, [("idle", 20), ("sign", 38), ("idle", 8), ("sign", 25), ("idle", 15), ("signdrop", 45), ("idle", 70),
                ("sign", 30), ("idle", 4), ("sign", 5), ("idle", 10), ("sign", 14), ("idle", 6), ("nopose", 12),
                ("sign", 20), ("idle", 60)]),
        (1.3333333, [("idle", 5), ("signdrop", 60), ("idle", 3), ("sign", 40), ("idle", 80), ("sign", 160),
                     ("idle", 12), ("sign", 28), ("idle", 100), ("sign", 30), ("idle", 3)]),
        (0.5625, [("idle", 15), ("sign", 5), ("idle", 20), ("sign", 7), ("idle", 14), ("sign", 60), ("idle", 140),
                  ("signdrop", 80), ("idle", 6), ("sign", 45), ("idle", 150), ("sign", 40), ("idle", 40),
                  ("sign", 36), ("idle", 135)]),
    ]
    for si, (aspect, plan) in enumerate(stream_plans):
        frames = make_stream(base, rng, 0, plan)
        n = len(frames)
        dts = rng.uniform(0.045, 0.11, n)
        dts[rng.random(n) < 0.04] += 0.15                 # occasional slow frames
        if si == 1:
            dts = np.full(n, 0.1)                        # exactly 10 fps -> exercises banker's rounding
        if si == 2:
            dts = rng.uniform(0.028, 0.036, n)            # ~33 fps: very short signs fall under min_sign
        nows = np.cumsum(dts) + 0.2
        aspects = np.full(n, aspect)
        ev = replay(list(frames), list(aspects), list(nows), predict, cfg)
        streams.append(dict(aspect=aspect, frames=enc(frames), nows=[float(x) for x in nows], events=ev))
        print(f"stream {si}: {n} frames, events:", {t: sum(e['type'] == t for e in ev) for t in ('sign', 'short', 'build')})

    # ---------------- model cases
    X = rng.normal(0, 1.2, (24, cfg["seq_len"], cfg["feature_dim"])).astype(np.float32)
    P = model.predict(X, verbose=0)

    # ---------------- camera-frame conversion cases (independent float reference + OpenCV resize)
    import cv2
    frame_cases = []
    W, H = 64, 48

    def yuv_to_rgb(Y, U, V):
        Uf = np.repeat(np.repeat(U, 2, 0), 2, 1).astype(np.float64) - 128
        Vf = np.repeat(np.repeat(V, 2, 0), 2, 1).astype(np.float64) - 128
        Yf = Y.astype(np.float64)
        rgb = np.stack([Yf + 1.402 * Vf, Yf - 0.344136 * Uf - 0.714136 * Vf, Yf + 1.772 * Uf], -1)
        return np.clip(np.round(rgb), 0, 255).astype(np.uint8)

    def pack(arr, row_stride, px_stride, fill=77):
        h, w = arr.shape
        buf = np.full(h * row_stride, fill, np.uint8)
        for y in range(h):
            for x in range(w):
                buf[y * row_stride + x * px_stride] = arr[y, x]
        return buf

    Y = rng.integers(0, 256, (H, W), dtype=np.uint8)
    U = rng.integers(0, 256, (H // 2, W // 2), dtype=np.uint8)
    V = rng.integers(0, 256, (H // 2, W // 2), dtype=np.uint8)
    base_rgb = yuv_to_rgb(Y, U, V)
    for rot in (0, 90, 180, 270):
        for mirror in (False, True):
            exp = np.rot90(base_rgb, k=-(rot // 90))            # clockwise
            if mirror:
                exp = exp[:, ::-1]
            tag = dict(rotation=rot, mirror=mirror, w=W, h=H, expected=enc8(np.ascontiguousarray(exp)))
            # (a) 3-plane YUV420, pixelStride 1, padded rows
            frame_cases.append(dict(tag, format="yuv420", planes=[
                dict(b=enc8(pack(Y, W + 8, 1)), row=W + 8, px=1),
                dict(b=enc8(pack(U, W // 2 + 4, 1)), row=W // 2 + 4, px=1),
                dict(b=enc8(pack(V, W // 2 + 4, 1)), row=W // 2 + 4, px=1)]))
            # (b) Android-style semi-planar: V,U interleaved, pixelStride 2
            vu = np.zeros(((H // 2) * (W + 6)), np.uint8)
            for y in range(H // 2):
                for x in range(W // 2):
                    vu[y * (W + 6) + x * 2] = V[y, x]
                    vu[y * (W + 6) + x * 2 + 1] = U[y, x]
            frame_cases.append(dict(tag, format="yuv420", planes=[
                dict(b=enc8(pack(Y, W + 8, 1)), row=W + 8, px=1),
                dict(b=enc8(vu[1:]), row=W + 6, px=2),        # U plane starts 1 byte in
                dict(b=enc8(vu), row=W + 6, px=2)]))          # V plane
            # (c) NV21 single plane
            nv = np.concatenate([Y.ravel(), np.stack([V, U], -1).reshape(H // 2, -1).ravel()])
            frame_cases.append(dict(tag, format="nv21", planes=[dict(b=enc8(nv), row=W, px=1)]))
            # (d) BGRA with padded rows
            bgra = np.full((H, W + 5, 4), 9, np.uint8)
            bgra[:, :W, 0], bgra[:, :W, 1], bgra[:, :W, 2], bgra[:, :W, 3] = base_rgb[..., 2], base_rgb[..., 1], base_rgb[..., 0], 255
            frame_cases.append(dict(tag, format="bgra8888", planes=[dict(b=enc8(bgra.ravel()), row=(W + 5) * 4, px=4)]))
    big = rng.integers(0, 256, (700, 1000, 3), dtype=np.uint8)
    big = cv2.GaussianBlur(big, (0, 0), 1.2)
    resized = cv2.resize(big, (640, int(round(700 * 640 / 1000))))
    resize_case = dict(src=enc8(big), w=1000, h=700, expected=enc8(resized), ew=640, eh=resized.shape[0])

    out = dict(seq_len=cfg["seq_len"], feature_dim=cfg["feature_dim"], cases=cases, streams=streams,
               model=dict(x=enc(X), p=enc(P)), frames=frame_cases, resize=resize_case)
    a.out.parent.mkdir(parents=True, exist_ok=True)
    a.out.write_text(json.dumps(out))
    print("wrote", a.out, a.out.stat().st_size // 1024, "KiB")


if __name__ == "__main__":
    main()
