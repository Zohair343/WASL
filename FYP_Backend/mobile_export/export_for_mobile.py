"""
Export the trained sign model for the Flutter app WITHOUT changing it.

  python mobile_export/export_for_mobile.py --out ../wasl_flutter/assets/recognition

Writes (full float32 precision, no quantisation, no pruning):
  sign_model.f32   all weights, little-endian float32, concatenated in manifest order
  sign_model.json  manifest: name, shape, offset (in floats) of every tensor
  config.json      exact copy of models/config.json (glosses, seq_len, rest_level, ...)
  holistic_landmarker.task   exact copy of the MediaPipe model used for training/inference
Also writes sign_model.onnx next to this script (out/), used only for desktop parity checks.

The original models/sign_model.keras is only READ. The script verifies the exported weights by
running a NumPy re-implementation against Keras on random inputs before it finishes.
"""
import argparse
import hashlib
import json
import os
import shutil
import sys
from pathlib import Path

os.environ.setdefault("TF_CPP_MIN_LOG_LEVEL", "3")
import numpy as np

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
sys.path.insert(0, str(HERE))
from np_reference import forward  # noqa: E402

# manifest name -> (layer name, weight index inside that layer's weight list)
def collect(model):
    L = {l.name: l for l in model.layers}
    w = {}
    for n in ("dense_3", "dense_4", "dense_5"):
        k, b = L[n].get_weights()
        w[f"{n}/kernel"], w[f"{n}/bias"] = k, b
    g, b = L["layer_normalization_1"].get_weights()
    w["layer_normalization_1/gamma"], w["layer_normalization_1/beta"] = g, b
    for tag, lname in (("gru2", "bidirectional_2"), ("gru3", "bidirectional_3")):
        fk, fr, fb, bk, br, bb = L[lname].get_weights()
        for d, (k, r, bi) in (("f", (fk, fr, fb)), ("b", (bk, br, bb))):
            w[f"{tag}_{d}/kernel"], w[f"{tag}_{d}/recurrent_kernel"], w[f"{tag}_{d}/bias"] = k, r, bi
    return {k: np.ascontiguousarray(v, dtype=np.float32) for k, v in w.items()}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--model-dir", type=Path, default=ROOT / "models")
    ap.add_argument("--out", type=Path, required=True)
    ap.add_argument("--no-onnx", action="store_true")
    a = ap.parse_args()

    import keras
    model = keras.models.load_model(str(a.model_dir / "sign_model.keras"), compile=False)
    cfg = json.loads((a.model_dir / "config.json").read_text())
    assert model.input_shape == (None, cfg["seq_len"], cfg["feature_dim"]), model.input_shape
    assert model.output_shape[-1] == len(cfg["glosses"])

    w = collect(model)
    a.out.mkdir(parents=True, exist_ok=True)
    manifest, off, blob = [], 0, []
    for name, arr in w.items():
        manifest.append(dict(name=name, shape=list(arr.shape), offset=off))
        blob.append(arr.ravel())
        off += arr.size
    data = np.concatenate(blob).astype("<f4")
    (a.out / "sign_model.f32").write_bytes(data.tobytes())
    (a.out / "sign_model.json").write_text(json.dumps(
        dict(format="wasl-gru-v1", dtype="float32", total_floats=int(off), tensors=manifest,
             seq_len=cfg["seq_len"], feature_dim=cfg["feature_dim"], classes=len(cfg["glosses"])), indent=1))
    shutil.copyfile(a.model_dir / "config.json", a.out / "config.json")
    task_src = a.model_dir / "holistic_landmarker.task"
    shutil.copyfile(task_src, a.out / "holistic_landmarker.task")
    print("sha256 holistic_landmarker.task:", hashlib.sha256(task_src.read_bytes()).hexdigest())

    # --- verify the export (re-read from disk) against Keras
    flat = np.frombuffer((a.out / "sign_model.f32").read_bytes(), dtype="<f4")
    w2 = {m["name"]: flat[m["offset"]:m["offset"] + int(np.prod(m["shape"]))].reshape(m["shape"]) for m in manifest}
    rng = np.random.default_rng(0)
    X = rng.normal(0, 1.5, size=(64, cfg["seq_len"], cfg["feature_dim"])).astype(np.float32)
    ref = model.predict(X, verbose=0)
    got = np.stack([forward(w2, x) for x in X])
    err = np.abs(ref - got).max()
    agree = (ref.argmax(1) == got.argmax(1)).mean()
    print(f"numpy-reference vs keras: max|dp|={err:.3e}  argmax agreement={agree:.3f}")
    assert err < 1e-4 and agree == 1.0, "export verification failed"

    if not a.no_onnx:
        import tensorflow as tf
        import tf2onnx
        outdir = HERE / "out"
        outdir.mkdir(exist_ok=True)
        spec = (tf.TensorSpec((1, cfg["seq_len"], cfg["feature_dim"]), tf.float32, name="features"),)
        tf2onnx.convert.from_keras(model, input_signature=spec, opset=17, output_path=str(outdir / "sign_model.onnx"))
        print("wrote", outdir / "sign_model.onnx")
    print("exported", off, "floats ->", a.out)


if __name__ == "__main__":
    main()
