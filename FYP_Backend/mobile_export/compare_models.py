"""Original Keras model vs ONNX export (onnxruntime) vs NumPy reference on identical input tensors."""
import os, sys, json
os.environ.setdefault("TF_CPP_MIN_LOG_LEVEL", "3")
from pathlib import Path
import numpy as np
HERE = Path(__file__).resolve().parent; ROOT = HERE.parent
sys.path.insert(0, str(HERE)); sys.path.insert(0, str(ROOT))
import keras, onnxruntime as ort
import sign_pipeline as sp
from np_reference import forward
m = keras.models.load_model(str(ROOT / "models/sign_model.keras"), compile=False)
cfg = json.loads((ROOT / "models/config.json").read_text())
man = json.loads((Path(sys.argv[1]) / "sign_model.json").read_text())
flat = np.frombuffer((Path(sys.argv[1]) / "sign_model.f32").read_bytes(), "<f4")
w = {t["name"]: flat[t["offset"]:t["offset"] + int(np.prod(t["shape"]))].reshape(t["shape"]) for t in man["tensors"]}
sess = ort.InferenceSession(str(HERE / "out/sign_model.onnx"))
rng = np.random.default_rng(7)
# realistic inputs: features from synthetic landmark streams + random tensors
import base64, zlib
g = json.loads(Path(sys.argv[2]).read_text())
dec = lambda e: np.frombuffer(zlib.decompress(base64.b64decode(e["z"])), "<f4").reshape(e["shape"])
X = [dec(c["features"]) for c in g["cases"]] + list(dec(g["model"]["x"]))
X += [rng.normal(0, s, (30, 262)).astype(np.float32) for s in (0.3, 1, 2, 4) for _ in range(120)]
X = np.stack(X).astype(np.float32)
k = m.predict(X, verbose=0, batch_size=64)
o = np.concatenate([sess.run(None, {"features": x[None]})[0] for x in X])
n = np.stack([forward(w, x) for x in X])
print(f"samples={len(X)}")
for name, p in (("onnx", o), ("numpy-export", n)):
    print(f"keras vs {name:13s}: max|dp|={np.abs(k-p).max():.2e}  top1 agreement={(k.argmax(1)==p.argmax(1)).mean():.4f}  top3-set agreement={np.mean([set(np.argsort(a)[-3:])==set(np.argsort(b)[-3:]) for a,b in zip(k,p)]):.4f}")
