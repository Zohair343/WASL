"""
Plain-NumPy forward pass of models/sign_model.keras, used to check the exported weights and the
Dart inference engine. It reproduces the Keras layers exactly:
  Dense(256) -> LayerNorm(eps=1e-3) -> ReLU -> BiGRU(128, seq) -> BiGRU(96) -> Dense(128, relu) -> Dense(48, softmax)
GRU = Keras GRU with reset_after=True (gate order z, r, h; tanh / sigmoid). Dropout is inactive at inference.
"""
import numpy as np


def _sigmoid(x):
    return 1.0 / (1.0 + np.exp(-x))


def gru_direction(x, kernel, rec, bias, reverse):
    """x: (T, D) -> hidden states (T, H) aligned to the ORIGINAL time axis."""
    T, _ = x.shape
    H = rec.shape[0]
    xs = x @ kernel + bias[0]                      # (T, 3H)
    h = np.zeros(H, np.float32)
    out = np.zeros((T, H), np.float32)
    order = range(T - 1, -1, -1) if reverse else range(T)
    for t in order:
        hi = h @ rec + bias[1]
        z = _sigmoid(xs[t, :H] + hi[:H])
        r = _sigmoid(xs[t, H:2 * H] + hi[H:2 * H])
        hh = np.tanh(xs[t, 2 * H:] + r * hi[2 * H:])
        h = (z * h + (1.0 - z) * hh).astype(np.float32)
        out[t] = h
    return out


def forward(w, x):
    """w: dict name->array (see export manifest); x: (30, 262) float32 -> (48,) probabilities."""
    x = x.astype(np.float32)
    h = x @ w["dense_3/kernel"] + w["dense_3/bias"]
    mu = h.mean(-1, keepdims=True)
    var = ((h - mu) ** 2).mean(-1, keepdims=True)
    h = (h - mu) / np.sqrt(var + 1e-3) * w["layer_normalization_1/gamma"] + w["layer_normalization_1/beta"]
    h = np.maximum(h, 0.0)
    f = gru_direction(h, w["gru2_f/kernel"], w["gru2_f/recurrent_kernel"], w["gru2_f/bias"], False)
    b = gru_direction(h, w["gru2_b/kernel"], w["gru2_b/recurrent_kernel"], w["gru2_b/bias"], True)
    h = np.concatenate([f, b], -1)
    f = gru_direction(h, w["gru3_f/kernel"], w["gru3_f/recurrent_kernel"], w["gru3_f/bias"], False)[-1]
    b = gru_direction(h, w["gru3_b/kernel"], w["gru3_b/recurrent_kernel"], w["gru3_b/bias"], True)[0]
    h = np.concatenate([f, b], -1)
    h = np.maximum(h @ w["dense_4/kernel"] + w["dense_4/bias"], 0.0)
    z = h @ w["dense_5/kernel"] + w["dense_5/bias"]
    z = z - z.max()
    e = np.exp(z)
    return (e / e.sum()).astype(np.float32)
