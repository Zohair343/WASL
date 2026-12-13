"""
Isolated sign-language recognition pipeline (MediaPipe keypoints + GRU).

14 signers x 48 signs x 1 video each, split BY SIGNER:
    S01 - S11 -> training
    S12       -> validation (picks the best epoch); then the final model is
                 retrained on S01 - S12 (all 12 training signers)
    S13, S14  -> final test (never seen during training)

Expected layout (either style works inside a signer folder):
    dataset/
        S01/
            S01_you.mp4            <- video directly in the signer folder
            S01_thank_you.mp4
            ...
        S02/
            S02_you/               <- or one sub-folder per sign
                anything.mp4
        ...
        S14/

Commands (run in this order):
    python sign_pipeline.py check       # shows which signs each signer is missing
    python sign_pipeline.py extract     # videos -> keypoint files (slow, run once)
    python sign_pipeline.py train       # trains on S01-S12
    python sign_pipeline.py evaluate    # final test on S13, S14
    python sign_pipeline.py live        # real-time recognition from webcam
"""

from __future__ import annotations

import os as _os
_os.environ.setdefault("GLOG_minloglevel", "2")        # hide MediaPipe C++ warnings
_os.environ.setdefault("TF_CPP_MIN_LOG_LEVEL", "2")
import argparse
import json
import math
import os
import re
import sys
import urllib.request
from collections import Counter, deque
from concurrent.futures import ProcessPoolExecutor, as_completed
from pathlib import Path

import cv2
import numpy as np

# =============================================================================
# 1. CONFIGURATION  (edit these to match your project)
# =============================================================================

PROJECT_ROOT = Path(__file__).resolve().parent
DATA_DIR = PROJECT_ROOT / "dataset"      # your raw videos
CACHE_DIR = PROJECT_ROOT / "keypoints"   # extracted keypoints (auto-generated)
MODEL_DIR = PROJECT_ROOT / "models"      # trained model + config (auto-generated)
REPORT_DIR = PROJECT_ROOT / "reports"    # evaluation results (auto-generated)

# Canonical gloss names. Folder names are matched case-insensitively and
# '-', ' ' and '/' are treated as '_' (so "Walaikum-Assalam" == "walaikum_assalam").
GLOSSES = [
    "no", "you", "yes", "why", "who", "where", "when", "what",
    "walaikum_assalam", "wait", "understand", "tomorrow", "today", "there",
    "thank_you", "student", "sorry", "see", "price", "police_station",
    "please", "now", "name", "like", "I", "hungry", "how", "help", "goodbye",
    "go", "give", "friend", "fine", "eat", "drink", "water", "want", "sick",
    "sad", "need", "mother", "hurt", "hospital", "home", "happy", "come",
    "assalam_o_alaikum", "good",
]

# Signer folder names are compared in lower case: "S01" -> "s01".
TEST_SIGNERS = ["s13", "s14"]   # 2 signers held out until the very end
VAL_SIGNERS = ["s12"]           # 1 of the 12 training signers, used to pick the best epoch;
                                # with --retrain-all (default) the final model trains on all 12

# Extra spellings accepted for a gloss (normalised: lower case, '_' separators).
GLOSS_ALIASES = {
    "no": "no_do_not", "do_not": "no_do_not", "no_donot": "no_do_not", "no_or_do_not": "no_do_not",
    "thankyou": "thank_you", "thanks": "thank_you", "policestation": "police_station",
    "walaikum_salam": "walaikum_assalam", "walaikumassalam": "walaikum_assalam",
    "assalamoalaikum": "assalam_o_alaikum", "assalam_alaikum": "assalam_o_alaikum",
    "good_bye": "goodbye", "me": "I",
    # spellings found in the WASL dataset
    "assalamualaikum": "assalam_o_alaikum", "asslamualaikum": "assalam_o_alaikum",
    "assalamu_alaikum": "assalam_o_alaikum", "assalam_u_alaikum": "assalam_o_alaikum",
    "walikumassalam": "walaikum_assalam", "walikum_assalam": "walaikum_assalam",
    "walaikum_salaam": "walaikum_assalam", "wa_alaikum_assalam": "walaikum_assalam",
    "policestaion": "police_station", "police_staion": "police_station",
}

VIDEO_EXTS = {".mp4", ".avi", ".mov", ".mkv", ".webm", ".m4v", ".wmv", ".mpg", ".mpeg",
              ".3gp", ".mts", ".m2ts", ".ts", ".flv"}

SEQ_LEN = 30            # every video is resampled to this many frames
REST_LEVEL = 1.25       # a hand counts as "signing" when its wrist is higher than
                        # shoulder line + REST_LEVEL x shoulder width (hands resting at the hips = idle)
USE_FACE = False        # True adds 21 face points (mouth/eyebrows) as features
MAX_FRAME_WIDTH = 640   # frames are downscaled to this width before MediaPipe

BATCH_SIZE = 32
AUG_REPEATS = 4         # each training video appears this many times per epoch (each time differently augmented)
MAX_EPOCHS = 150
LEARNING_RATE = 1e-3
EARLY_STOP_PATIENCE = 25
SEED = 42

HOLISTIC_TASK_URL = ("https://storage.googleapis.com/mediapipe-models/holistic_landmarker/"
                     "holistic_landmarker/float16/latest/holistic_landmarker.task")
HOLISTIC_TASK_PATH = MODEL_DIR / "holistic_landmarker.task"

# =============================================================================
# 2. RAW KEYPOINT LAYOUT  (what is stored per frame in the cache)
# =============================================================================
# pose: 33 points x (x, y, z, visibility) | left hand: 21 x (x,y,z)
# right hand: 21 x (x,y,z) | face subset: 21 x (x,y,z)

FACE_SUBSET = [1, 61, 291, 0, 17, 13, 14, 78, 308,      # nose tip + lips
               70, 105, 107, 336, 334, 300,            # eyebrows
               33, 133, 362, 263, 152, 10]             # eyes, chin, forehead
POSE_SL = slice(0, 132)
LH_SL = slice(132, 195)
RH_SL = slice(195, 258)
FACE_SL = slice(258, 321)
RAW_DIM = 321
UPPER_BODY = list(range(25))   # pose points 0..24 (legs are irrelevant)

HAND_CONNECTIONS = [(0, 1), (1, 2), (2, 3), (3, 4), (0, 5), (5, 6), (6, 7), (7, 8),
                    (5, 9), (9, 10), (10, 11), (11, 12), (9, 13), (13, 14), (14, 15),
                    (15, 16), (13, 17), (17, 18), (18, 19), (19, 20), (0, 17)]
POSE_CONNECTIONS = [(11, 12), (11, 13), (13, 15), (12, 14), (14, 16),
                    (11, 23), (12, 24), (23, 24)]


def norm_name(name: str) -> str:
    return re.sub(r"[\s\-/]+", "_", name.strip()).lower()


GLOSS_LOOKUP = {norm_name(g): g for g in GLOSSES}
assert len(GLOSS_LOOKUP) == len(GLOSSES), "Duplicate gloss names after normalisation"
GLOSS_LOOKUP.update({k: v for k, v in GLOSS_ALIASES.items() if k not in GLOSS_LOOKUP})


# Signer prefix: "S01", "SO1" (letter O instead of zero), "S010", "signer_3" ...
_SIGNER_RE = r"(?:s|signer)_?([0-9o]*[0-9][0-9o]*)"


def signer_id(name: str) -> str:
    """Folder/prefix -> canonical id: 'S01', 'SO1', 'S001' -> 's01';  'S010' -> 's10'."""
    n = norm_name(name)
    m = re.fullmatch(_SIGNER_RE, n)
    return f"s{int(m.group(1).replace('o', '0')):02d}" if m else n


def file_signer(name: str):
    m = re.match(_SIGNER_RE + "_", norm_name(name))
    return f"s{int(m.group(1).replace('o', '0')):02d}" if m else None


def gloss_from_name(name: str, signer: str = ""):
    """'S01_thank_you' / 'SO1_thankyou' / 'thank_you' -> 'thank_you' (None if unknown)."""
    n = re.sub("^" + _SIGNER_RE + "_", "", norm_name(name))
    n = re.sub(r"_(\d+|v\d+|rep\d+|take\d+)$", "", n)   # drop trailing repetition numbers
    return GLOSS_LOOKUP.get(n)


# =============================================================================
# 3. MEDIAPIPE WRAPPER  (works with old `mp.solutions` AND new Tasks API)
# =============================================================================

def pick_backend() -> str:
    import mediapipe as mp
    if hasattr(mp, "solutions") and hasattr(mp.solutions, "holistic"):
        return "legacy"
    return "tasks"


def ensure_task_model() -> Path:
    if not HOLISTIC_TASK_PATH.exists():
        HOLISTIC_TASK_PATH.parent.mkdir(parents=True, exist_ok=True)
        print(f"Downloading MediaPipe holistic model -> {HOLISTIC_TASK_PATH}")
        urllib.request.urlretrieve(HOLISTIC_TASK_URL, HOLISTIC_TASK_PATH)
    return HOLISTIC_TASK_PATH


class HolisticExtractor:
    """Create a NEW instance for every video so tracking state never leaks between videos."""

    def __init__(self, backend: str, hand_conf: float = 0.5, keep_face: bool = False):
        import mediapipe as mp
        self.backend = backend
        self._ts = -1
        self.keep_face = keep_face
        self.face_xy = None          # full face mesh of the last frame (for drawing only)
        if backend == "legacy":
            self._model = mp.solutions.holistic.Holistic(
                static_image_mode=False, model_complexity=1,
                min_detection_confidence=min(0.5, hand_conf), min_tracking_confidence=hand_conf)
        else:
            from mediapipe.tasks.python import BaseOptions, vision
            opts = vision.HolisticLandmarkerOptions(
                base_options=BaseOptions(model_asset_path=str(ensure_task_model())),
                running_mode=vision.RunningMode.VIDEO,
                min_pose_detection_confidence=0.5,
                min_hand_landmarks_confidence=hand_conf)
            self._model = vision.HolisticLandmarker.create_from_options(opts)
            self._mp = mp

    def process(self, frame_bgr: np.ndarray, timestamp_ms: int) -> np.ndarray:
        rgb = cv2.cvtColor(frame_bgr, cv2.COLOR_BGR2RGB)
        if self.backend == "legacy":
            rgb.flags.writeable = False
            r = self._model.process(rgb)
            pose = r.pose_landmarks.landmark if r.pose_landmarks else None
            face = r.face_landmarks.landmark if r.face_landmarks else None
            lh = r.left_hand_landmarks.landmark if r.left_hand_landmarks else None
            rh = r.right_hand_landmarks.landmark if r.right_hand_landmarks else None
        else:
            ts = max(int(timestamp_ms), self._ts + 1)  # must strictly increase
            self._ts = ts
            img = self._mp.Image(image_format=self._mp.ImageFormat.SRGB, data=np.ascontiguousarray(rgb))
            r = self._model.detect_for_video(img, ts)
            pose = r.pose_landmarks or None
            face = r.face_landmarks or None
            lh = r.left_hand_landmarks or None
            rh = r.right_hand_landmarks or None
        if self.keep_face:
            self.face_xy = np.array([[p.x, p.y] for p in face]) if face else None
        return landmarks_to_raw(pose, face, lh, rh)

    def close(self):
        try:
            self._model.close()
        except Exception:
            pass


def landmarks_to_raw(pose, face, lh, rh) -> np.ndarray:
    out = np.zeros(RAW_DIM, dtype=np.float32)
    if pose:
        out[POSE_SL] = np.array([[p.x, p.y, p.z, p.visibility or 0.0] for p in pose[:33]]).ravel()
    if lh:
        out[LH_SL] = np.array([[p.x, p.y, p.z] for p in lh[:21]]).ravel()
    if rh:
        out[RH_SL] = np.array([[p.x, p.y, p.z] for p in rh[:21]]).ravel()
    if face and len(face) >= 468:
        out[FACE_SL] = np.array([[face[i].x, face[i].y, face[i].z] for i in FACE_SUBSET]).ravel()
    return out


def resize_frame(frame: np.ndarray) -> np.ndarray:
    h, w = frame.shape[:2]
    if w > MAX_FRAME_WIDTH:
        frame = cv2.resize(frame, (MAX_FRAME_WIDTH, int(round(h * MAX_FRAME_WIDTH / w))))
    return frame


_FACE_CONTOURS = None


def face_contours():
    """Face outline / eyes / eyebrows / lips connections from whichever MediaPipe API is installed."""
    global _FACE_CONTOURS
    if _FACE_CONTOURS is None:
        _FACE_CONTOURS = []
        try:
            import mediapipe as mp
            if hasattr(mp, "solutions"):
                _FACE_CONTOURS = [tuple(c) for c in mp.solutions.face_mesh.FACEMESH_CONTOURS]
            else:
                from mediapipe.tasks.python import vision
                _FACE_CONTOURS = [(c.start, c.end) for c in
                                  vision.FaceLandmarksConnections.FACE_LANDMARKS_CONTOURS]
        except Exception:
            pass
    return _FACE_CONTOURS


def draw_raw(image: np.ndarray, raw: np.ndarray, face_xy=None) -> None:
    h, w = image.shape[:2]
    if face_xy is not None and len(face_xy) >= 468:
        fp = (face_xy[:, :2] * [w, h]).astype(int)
        conns = face_contours()
        if conns:
            for a, b in conns:
                if a < len(fp) and b < len(fp):
                    cv2.line(image, tuple(fp[a]), tuple(fp[b]), (80, 256, 121), 1)
        else:
            for p in fp[::3]:
                cv2.circle(image, tuple(p), 1, (80, 256, 121), -1)

    def pts(sl, n, stride):
        a = raw[sl].reshape(n, stride)
        return None if not np.any(a) else [(int(p[0] * w), int(p[1] * h)) for p in a]

    pose = pts(POSE_SL, 33, 4)
    if pose:
        for a, b in POSE_CONNECTIONS:
            cv2.line(image, pose[a], pose[b], (80, 44, 121), 2)
    for sl, col in ((LH_SL, (121, 22, 76)), (RH_SL, (245, 117, 66))):
        hand = pts(sl, 21, 3)
        if hand:
            for a, b in HAND_CONNECTIONS:
                cv2.line(image, hand[a], hand[b], col, 2)
            for p in hand:
                cv2.circle(image, p, 3, (255, 255, 255), -1)


# =============================================================================
# 4. FEATURE ENGINEERING  (shared by training, evaluation and live mode)
# =============================================================================

def hands_present(raw: np.ndarray) -> np.ndarray:
    return (np.abs(raw[:, LH_SL]).sum(1) > 0) | (np.abs(raw[:, RH_SL]).sum(1) > 0)


def signing_activity(raw: np.ndarray, aspect: float, rest_level: float = REST_LEVEL) -> np.ndarray:
    """
    Per frame: True when at least one detected hand is raised above the resting position.
    Used both to trim training videos and to find where a sign starts/ends in live mode,
    so training and live data are cut in exactly the same way.
    """
    T = len(raw)
    pose = raw[:, POSE_SL].reshape(T, 33, 4)
    pose_ok = np.abs(raw[:, POSE_SL]).sum(1) > 0
    sh_y = (pose[:, 11, 1] + pose[:, 12, 1]) / 2
    sw = np.linalg.norm((pose[:, 11, :2] - pose[:, 12, :2]) * [aspect, 1.0], axis=1)
    limit = sh_y + rest_level * np.maximum(sw, 1e-3)
    active = np.zeros(T, dtype=bool)
    for sl in (LH_SL, RH_SL):
        hand = raw[:, sl].reshape(T, 21, 3)
        ok = np.abs(hand).sum((1, 2)) > 0
        raised = hand[:, 0, 1] < limit           # wrist above the rest line (y grows downwards)
        active |= ok & np.where(pose_ok, raised, True)
    return active


def fill_hand_gaps(raw: np.ndarray, max_gap: int = 6) -> np.ndarray:
    """MediaPipe often loses a hand for a few frames during fast movement or when the hands
    overlap. Short gaps BETWEEN two detections are filled by linear interpolation."""
    out = None
    for sl in (LH_SL, RH_SL):
        ok = np.abs(raw[:, sl]).sum(1) > 0
        idx = np.flatnonzero(ok)
        if idx.size < 2:
            continue
        gaps = np.flatnonzero(np.diff(idx) > 1)
        for g in gaps:
            a, b = idx[g], idx[g + 1]
            if b - a - 1 > max_gap:
                continue
            if out is None:
                out = raw.copy()
            t = (np.arange(a + 1, b) - a) / (b - a)
            out[a + 1:b, sl] = (1 - t)[:, None] * raw[a, sl] + t[:, None] * raw[b, sl]
    return raw if out is None else out


def trim_to_signing(raw: np.ndarray, aspect: float = 1.0, mode: str = "activity",
                    margin: int = 2) -> np.ndarray:
    """Drop idle frames at the start and end of a recording."""
    idx = np.flatnonzero(signing_activity(raw, aspect)) if mode == "activity" else np.array([], int)
    if idx.size < 3:                                       # fallback: any visible hand
        idx = np.flatnonzero(hands_present(raw))
    if idx.size == 0:
        return raw
    return raw[max(idx[0] - margin, 0): min(idx[-1] + margin + 1, len(raw))]


def resample(raw: np.ndarray, n: int = SEQ_LEN) -> np.ndarray:
    idx = np.linspace(0, len(raw) - 1, n).round().astype(int)
    return raw[idx]


def feature_dim(use_face: bool = USE_FACE) -> int:
    return len(UPPER_BODY) * 2 + 2 * (1 + 42 + 63) + (len(FACE_SUBSET) * 2 if use_face else 0)


def raw_to_features(raw: np.ndarray, aspect: float, use_face: bool = USE_FACE) -> np.ndarray:
    """
    Signer-independent features:
      * x is multiplied by width/height so geometry is the same for portrait and landscape video
      * everything is centred on the shoulder midpoint and scaled by shoulder width
        (removes signer position, distance from camera and body size)
      * hand shape is also encoded relative to the wrist and scaled by palm size
    """
    T = len(raw)
    pose = raw[:, POSE_SL].reshape(T, 33, 4)[..., :2].copy()
    pose[..., 0] *= aspect
    pose_ok = np.abs(raw[:, POSE_SL]).sum(1) > 0

    l_sh, r_sh = pose[:, 11], pose[:, 12]
    center = (l_sh + r_sh) / 2
    scale = np.linalg.norm(l_sh - r_sh, axis=1)
    valid = pose_ok & (scale > 1e-3)
    if valid.any():
        center[~valid] = center[valid].mean(0)
        scale[~valid] = np.median(scale[valid])
    else:
        center[:] = (0.5 * aspect, 0.5)
        scale[:] = 0.3
    c, s = center[:, None, :], scale[:, None, None]

    feats = [np.where(pose_ok[:, None], ((pose[:, UPPER_BODY] - c) / s).reshape(T, -1), 0.0)]

    for sl in (LH_SL, RH_SL):
        hand = raw[:, sl].reshape(T, 21, 3).copy()
        ok = np.abs(hand).sum((1, 2)) > 0
        hand[..., 0] *= aspect
        hand[..., 2] *= aspect
        pos = ((hand[..., :2] - c) / s).reshape(T, -1)
        size = np.maximum(np.linalg.norm(hand[:, 9, :2] - hand[:, 0, :2], axis=1), 1e-4)
        shape = ((hand - hand[:, :1]) / size[:, None, None]).reshape(T, -1)
        feats += [ok[:, None].astype(np.float32),
                  np.where(ok[:, None], pos, 0.0),
                  np.where(ok[:, None], shape, 0.0)]

    if use_face:
        face = raw[:, FACE_SL].reshape(T, 21, 3)[..., :2].copy()
        ok = np.abs(face).sum((1, 2)) > 0
        face[..., 0] *= aspect
        feats.append(np.where(ok[:, None], ((face - c) / s).reshape(T, -1), 0.0))

    return np.clip(np.concatenate(feats, axis=1), -10, 10).astype(np.float32)


# Left/right landmark pairs, used for mirror augmentation
POSE_MIRROR = list(range(33))
for _a, _b in [(1, 4), (2, 5), (3, 6), (7, 8), (9, 10), (11, 12), (13, 14), (15, 16), (17, 18),
               (19, 20), (21, 22), (23, 24), (25, 26), (27, 28), (29, 30), (31, 32)]:
    POSE_MIRROR[_a], POSE_MIRROR[_b] = _b, _a
_FACE_PAIRS = {61: 291, 78: 308, 70: 300, 105: 334, 107: 336, 33: 263, 133: 362}
_FACE_PAIRS.update({v: k for k, v in _FACE_PAIRS.items()})
FACE_MIRROR = [FACE_SUBSET.index(_FACE_PAIRS.get(i, i)) for i in FACE_SUBSET]

# Augmentation strength (training only). Set a probability to 0 to switch that augmentation off.
AUG = dict(
    mirror_p=0.5,          # flip left/right AND swap hands -> left-handed / mirrored signers
    crop=(0.8, 1.0),       # keep 80-100% of the sign (start/end timing differences)
    time_warp_p=0.5,       # uneven speed inside the sign (fast start, slow end, ...)
    rotate_deg=12, scale=(0.85, 1.15), shift=0.06, shear=0.12,   # camera position / angle / distance
    hand_shift=0.03, hand_scale=(0.9, 1.1),                     # signers' hand size / placement
    hand_drop_p=0.3, hand_drop_frac=0.12,                       # MediaPipe missing a hand in some frames
    noise=0.003,                                                 # landmark jitter
)


def mirror_raw(raw: np.ndarray) -> np.ndarray:
    """Horizontal flip: x -> 1-x, left hand <-> right hand, left/right body points swapped."""
    out = raw.copy()
    T = len(raw)
    pose = raw[:, POSE_SL].reshape(T, 33, 4)[:, POSE_MIRROR].copy()
    lh, rh = raw[:, LH_SL].reshape(T, 21, 3).copy(), raw[:, RH_SL].reshape(T, 21, 3).copy()
    face = raw[:, FACE_SL].reshape(T, 21, 3)[:, FACE_MIRROR].copy()
    for pts in (pose, lh, rh, face):
        ok = np.abs(pts).sum((1, 2)) > 0
        pts[ok, :, 0] = 1.0 - pts[ok, :, 0]
    out[:, POSE_SL] = pose.reshape(T, -1)
    out[:, LH_SL], out[:, RH_SL] = rh.reshape(T, -1), lh.reshape(T, -1)
    out[:, FACE_SL] = face.reshape(T, -1)
    return out


def augment_raw(raw: np.ndarray, aspect: float, rng: np.random.Generator) -> np.ndarray:
    """Random, realistic variations of one recording (applied only to detected points)."""
    T = len(raw)
    # --- time: random crop + uneven speed
    if T > 8:
        keep = max(6, int(round(T * rng.uniform(*AUG["crop"]))))
        start = rng.integers(0, T - keep + 1)
        raw = raw[start:start + keep]
        T = len(raw)
    if T > 8 and rng.random() < AUG["time_warp_p"]:
        speed = np.interp(np.linspace(0, 1, T), np.linspace(0, 1, 4), rng.uniform(0.6, 1.4, 4))
        pos = np.concatenate([[0], np.cumsum(speed)[:-1]])
        raw = raw[np.round(pos / pos[-1] * (T - 1)).astype(int)]
    raw = raw.copy()
    if rng.random() < AUG["mirror_p"]:
        raw = mirror_raw(raw)

    # --- whole-image geometry: rotation, scale, shear, shift
    ang = np.deg2rad(rng.uniform(-AUG["rotate_deg"], AUG["rotate_deg"]))
    sx, sy = rng.uniform(*AUG["scale"], size=2)
    sh = rng.uniform(-AUG["shear"], AUG["shear"])
    tx, ty = rng.uniform(-AUG["shift"], AUG["shift"], size=2)
    cos, sin = np.cos(ang), np.sin(ang)

    def geo(block, stride, extra=None):
        pts = block.reshape(len(block), block.shape[1] // stride, stride)
        ok = np.abs(pts).sum((1, 2)) > 0
        X = (pts[ok, :, 0] - 0.5) * aspect
        Y = pts[ok, :, 1] - 0.5
        X = X + sh * Y
        Xr, Yr = (cos * X - sin * Y) * sx, (sin * X + cos * Y) * sy
        if extra is not None:                         # per-hand size/placement change around the wrist
            hs, (hx, hy) = extra
            wx, wy = Xr[:, :1], Yr[:, :1]
            Xr, Yr = wx + (Xr - wx) * hs + hx, wy + (Yr - wy) * hs + hy
            pts[ok, :, 2] *= hs
        pts[ok, :, 0] = Xr / aspect + 0.5 + tx
        pts[ok, :, 1] = Yr + 0.5 + ty
        pts[ok, :, :3] += rng.normal(0, AUG["noise"], size=pts[ok, :, :3].shape)
        return pts.reshape(len(block), -1)

    raw[:, POSE_SL] = geo(raw[:, POSE_SL], 4)
    raw[:, FACE_SL] = geo(raw[:, FACE_SL], 3)
    for sl in (LH_SL, RH_SL):
        extra = (rng.uniform(*AUG["hand_scale"]), rng.uniform(-AUG["hand_shift"], AUG["hand_shift"], 2))
        raw[:, sl] = geo(raw[:, sl], 3, extra)
        if rng.random() < AUG["hand_drop_p"]:          # simulate missed detections
            drop = rng.random(len(raw)) < rng.uniform(0, AUG["hand_drop_frac"])
            raw[drop, sl] = 0.0
    return raw


def make_sample(raw, aspect, use_face=USE_FACE, rng=None, trim_mode="activity") -> np.ndarray:
    raw = trim_to_signing(fill_hand_gaps(raw), aspect, trim_mode)
    if rng is not None:
        raw = augment_raw(raw, aspect, rng)
    return raw_to_features(resample(raw, SEQ_LEN), aspect, use_face)


# =============================================================================
# 5. DATASET SCANNING
# =============================================================================

def scan_videos(data_dir: Path):
    """
    Returns ([(signer, gloss, video_path)], [skipped files with the reason]).
    Every file below a signer folder is examined (any depth), e.g.
        S01/S01_you.mp4   S01/S01_you/clip.mp4   S01/S01/S01_you.mp4   S01/you/1.mp4
    The sign is taken from the file name; if that fails, from the parent folder name(s).
    """
    if not data_dir.exists():
        sys.exit(f"Data folder not found: {data_dir}\nPut your S01 ... S14 folders inside it.")
    items, skipped, mismatch = [], [], Counter()
    for signer_dir in sorted(p for p in data_dir.iterdir() if p.is_dir()):
        signer = signer_id(signer_dir.name)
        files = sorted(f for f in signer_dir.rglob("*") if f.is_file())
        if not files:
            skipped.append(f"{signer_dir.name}/  -> folder is EMPTY")
        for f in files:
            rel = f.relative_to(data_dir)
            if f.suffix.lower() not in VIDEO_EXTS:
                skipped.append(f"{rel}  -> not a supported video type ({f.suffix or 'no extension'})")
                continue
            gloss = gloss_from_name(f.stem, signer)
            parent = f.parent
            while gloss is None and parent != signer_dir:
                gloss = gloss_from_name(parent.name, signer)
                parent = parent.parent
            if gloss is None:
                skipped.append(f"{rel}  -> name does not match any sign")
                continue
            fsig = file_signer(f.stem)
            if fsig and fsig != signer:
                mismatch[(signer_dir.name, fsig)] += 1
            items.append((signer, gloss, f))
    for (folder, fsig), c in sorted(mismatch.items()):
        skipped.append(f"{folder}/  -> WARNING (files still used as {signer_id(folder).upper()}): {c} file names "
                       f"start with {fsig.upper()}. Make sure this folder contains ONE person only.")
    return items, skipped


def cache_path(cache_dir: Path, signer: str, gloss: str, video: Path) -> Path:
    return cache_dir / signer / gloss / (video.name + ".npz")


def load_cache(cache_dir: Path):
    samples = []
    unknown = Counter()
    for f in sorted(cache_dir.glob("*/*/*.npz")):
        # folder names written by older versions (e.g. "no", "i") are mapped to the current names
        gloss = GLOSS_LOOKUP.get(norm_name(f.parent.name))
        if gloss is None:
            unknown[f.parent.name] += 1
            continue
        d = np.load(f)
        samples.append(dict(raw=d["raw"], aspect=float(d["aspect"]), gloss=gloss, fps=float(d["fps"]),
                            signer=signer_id(f.parent.parent.name), backend=str(d["backend"]), file=str(f)))
    if unknown:
        print("WARNING: keypoint folders not matching any sign were IGNORED:",
              ", ".join(f"{k} ({v} files)" for k, v in unknown.items()))
    return samples


# =============================================================================
# 6. COMMANDS
# =============================================================================

def cmd_check(args):
    items, unknown = scan_videos(args.data_dir)
    counts = Counter((s, g) for s, g, _ in items)
    signers = sorted({s for s, _, _ in items} | {signer_id(p.name) for p in args.data_dir.iterdir() if p.is_dir()})
    print(f"Glosses defined: {len(GLOSSES)}   Signer folders: {len(signers)}   Videos found: {len(items)}\n")
    for s in signers:
        n = sum(counts[(s, g)] for g in GLOSSES)
        missing = [g for g in GLOSSES if counts[(s, g)] == 0]
        role = "TEST" if s in args.test_signers else "VAL" if s in args.val_signers else "train"
        line = f"  {s:<12} [{role:<5}] videos={n:<5}"
        print(line + (f" MISSING {len(missing)}: {', '.join(missing[:8])}{' ...' if len(missing) > 8 else ''}" if missing else " complete"))
    dup = [f"{s}/{g}({c})" for (s, g), c in counts.items() if c > 1]
    if dup:
        print(f"\nNote: more than one video for: {', '.join(dup[:20])}  (fine if they are real repetitions)")
    per_gloss = Counter(g for _, g, _ in items)
    low = [f"{g}({per_gloss[g]})" for g in GLOSSES if per_gloss[g] < 5]
    if low:
        print(f"\nGlosses with fewer than 5 videos in total: {', '.join(low)}")
    if unknown:
        print(f"\nSkipped / suspicious files ({len(unknown)}):")
        for u in unknown:
            print("   ", u)
        print("Fix the names (or add the spelling to GLOSS_ALIASES) and run check again.")
    if args.verify:
        print("\nOpening every video to verify it is readable...")
        bad, big, res = [], [], Counter()
        for _, _, v in items:
            cap = cv2.VideoCapture(str(v))
            ok, _ = cap.read()
            w, h = int(cap.get(cv2.CAP_PROP_FRAME_WIDTH)), int(cap.get(cv2.CAP_PROP_FRAME_HEIGHT))
            fps, n = cap.get(cv2.CAP_PROP_FPS) or 0, int(cap.get(cv2.CAP_PROP_FRAME_COUNT))
            cap.release()
            if not ok:
                bad.append(str(v))
                continue
            res[f"{w}x{h}"] += 1
            if w * h > 1920 * 1080:
                big.append(f"{w}x{h} {fps:.0f}fps {n} frames  {v}")
        print("Resolutions: " + ", ".join(f"{k} ({c} videos)" for k, c in res.most_common()))
        print(f"Unreadable videos: {len(bad)}")
        for b in bad:
            print("   ", b)
        if big:
            print(f"Videos larger than Full HD ({len(big)}) - these need the most memory during extract:")
            for b in big:
                print("   ", b)


class _MuteNativeStderr:
    """Silence C++ log spam (e.g. 'inference_feedback_manager') from MediaPipe while it runs."""
    def __enter__(self):
        try:
            sys.stderr.flush()
            self._saved = os.dup(2)
            self._null = os.open(os.devnull, os.O_WRONLY)
            os.dup2(self._null, 2)
        except OSError:
            self._saved = None
        return self

    def __exit__(self, *exc):
        if self._saved is not None:
            os.dup2(self._saved, 2)
            os.close(self._saved)
            os.close(self._null)
        return False


def extract_one(video: str, out: str, backend: str, quiet: bool = True, hand_conf: float = 0.5):
    """Never raises: a broken or too-large video is reported and skipped, the rest continues."""
    try:
        if quiet:
            with _MuteNativeStderr():
                return _extract_one(video, out, backend, hand_conf)
        return _extract_one(video, out, backend, hand_conf)
    except Exception as e:                      # e.g. out of memory on a 4K video, corrupt file
        msg = str(e).splitlines()[0][:120] if str(e) else ""
        if isinstance(e, MemoryError) or "allocate" in msg or "exception set" in msg:
            msg = "OUT OF MEMORY - rerun extract with --workers 1"
        return video, f"ERROR {type(e).__name__}: {msg}"


def _extract_one(video: str, out: str, backend: str, hand_conf: float = 0.5):
    cap = cv2.VideoCapture(video)
    if not cap.isOpened():
        return video, "cannot open"
    fps = cap.get(cv2.CAP_PROP_FPS) or 30.0
    if not (1 <= fps <= 240):
        fps = 30.0
    ex = HolisticExtractor(backend, hand_conf=hand_conf)
    frames, aspect, i = [], None, 0
    try:
        while True:
            ok, frame = cap.read()
            if not ok:
                break
            frame = resize_frame(frame)
            if aspect is None:
                aspect = frame.shape[1] / frame.shape[0]
            frames.append(ex.process(frame, i * 1000.0 / fps))
            i += 1
    finally:
        ex.close()
        cap.release()
    if not frames:
        return video, "no frames"
    raw = np.stack(frames)
    Path(out).parent.mkdir(parents=True, exist_ok=True)
    np.savez_compressed(out, raw=raw, aspect=aspect, fps=fps, backend=backend)
    hand_ratio = float(hands_present(raw).mean())
    return video, ("ok" if hand_ratio > 0 else "WARNING no hands detected") + f" ({len(raw)} frames)"


def cmd_extract(args):
    backend = args.backend if args.backend != "auto" else pick_backend()
    if backend == "tasks":
        ensure_task_model()
    items, unknown = scan_videos(args.data_dir)
    todo = [(str(v), str(cache_path(args.cache_dir, s, g, v)))
            for s, g, v in items
            if args.overwrite or not cache_path(args.cache_dir, s, g, v).exists()]
    per_signer = Counter(s for s, _, _ in items)
    print("Videos found per signer: " + ", ".join(f"{k}={v}" for k, v in sorted(per_signer.items())))
    n_skip = sum("WARNING" not in u for u in unknown)
    if n_skip:
        print(f"!! {n_skip} files were SKIPPED (bad name / type). Run:  python sign_pipeline.py check")
    print(f"MediaPipe backend: {backend} | videos: {len(items)} | to extract: {len(todo)} | workers: {args.workers}")
    problems = []
    if args.workers <= 1:
        for k, (v, o) in enumerate(todo, 1):
            _, msg = extract_one(v, o, backend, True, args.hand_confidence)
            print(f"[{k}/{len(todo)}] {msg:<35} {v}")
            if not msg.startswith("ok"):
                problems.append((v, msg))
    else:
        with ProcessPoolExecutor(max_workers=args.workers) as pool:
            futs = {pool.submit(extract_one, v, o, backend, True, args.hand_confidence): v for v, o in todo}
            for k, f in enumerate(as_completed(futs), 1):
                try:
                    v, msg = f.result()
                except Exception as e:          # a worker process died (usually out of memory)
                    v, msg = futs[f], f"ERROR worker crashed ({type(e).__name__}) - rerun with --workers 1"
                print(f"[{k}/{len(todo)}] {msg:<35} {v}")
                if not msg.startswith("ok"):
                    problems.append((v, msg))
    print(f"\nDone. Problems: {len(problems)}")
    if problems:
        print("Videos with problems were NOT saved. Simply run extract again (finished videos are skipped),"
              " using --workers 1 if memory was the problem.")
    for v, m in problems:
        print(f"   {m}: {v}")


def split_samples(samples, test_signers, val_signers):
    test_s, val_s = set(test_signers), set(val_signers)
    assert not (test_s & val_s), "A signer cannot be both validation and test"
    train = [s for s in samples if s["signer"] not in test_s | val_s]
    val = [s for s in samples if s["signer"] in val_s]
    test = [s for s in samples if s["signer"] in test_s]
    return train, val, test


def import_keras():
    os.environ.setdefault("TF_CPP_MIN_LOG_LEVEL", "2")
    from tensorflow import keras
    return keras


def build_model(keras, n_features, n_classes):
    L = keras.layers
    inp = keras.Input(shape=(SEQ_LEN, n_features))
    x = L.Dense(256)(inp)
    x = L.LayerNormalization()(x)
    x = L.Activation("relu")(x)
    x = L.Dropout(0.2)(x)
    x = L.Bidirectional(L.GRU(128, return_sequences=True))(x)
    x = L.Dropout(0.3)(x)
    x = L.Bidirectional(L.GRU(96))(x)
    x = L.Dropout(0.4)(x)
    x = L.Dense(128, activation="relu")(x)
    x = L.Dropout(0.4)(x)
    out = L.Dense(n_classes, activation="softmax")(x)
    model = keras.Model(inp, out)
    model.compile(optimizer=keras.optimizers.Adam(LEARNING_RATE),
                  loss=keras.losses.CategoricalCrossentropy(label_smoothing=0.1),
                  metrics=["accuracy", keras.metrics.TopKCategoricalAccuracy(k=5, name="top5")])
    return model


def make_batch_generator(keras, samples, n_classes, use_face, augment, seed):
    class Gen(keras.utils.Sequence):
        def __init__(self):
            super().__init__()
            self.rng = np.random.default_rng(seed)
            self.order = np.tile(np.arange(len(samples)), AUG_REPEATS if augment else 1)
            self.rng.shuffle(self.order)

        def __len__(self):
            return math.ceil(len(self.order) / BATCH_SIZE)

        def __getitem__(self, i):
            idx = self.order[i * BATCH_SIZE:(i + 1) * BATCH_SIZE]
            X = np.stack([make_sample(samples[j]["raw"], samples[j]["aspect"], use_face,
                                      self.rng if augment else None) for j in idx])
            y = np.zeros((len(idx), n_classes), dtype=np.float32)
            y[np.arange(len(idx)), [GLOSSES.index(samples[j]["gloss"]) for j in idx]] = 1
            return X, y

        def on_epoch_end(self):
            self.rng.shuffle(self.order)
    return Gen()


def to_arrays(samples, use_face):
    X = np.stack([make_sample(s["raw"], s["aspect"], use_face) for s in samples])
    y = np.array([GLOSSES.index(s["gloss"]) for s in samples])
    return X, y


def cmd_train(args):
    samples = load_cache(args.cache_dir)
    if not samples:
        sys.exit("No extracted keypoints found. Run:  python sign_pipeline.py extract")
    train, val, test = split_samples(samples, args.test_signers, args.val_signers)
    print(f"Samples  train={len(train)} ({sorted({s['signer'] for s in train})})")
    print(f"         val={len(val)} ({sorted({s['signer'] for s in val})})")
    print(f"         test={len(test)} (NOT used for training) ({sorted({s['signer'] for s in test})})")
    if not train:
        sys.exit("No training samples.")
    missing = [g for g in GLOSSES if g not in {s['gloss'] for s in train}]
    if missing:
        print(f"WARNING: these glosses have NO training videos and can never be predicted: {missing}")

    keras = import_keras()
    keras.utils.set_random_seed(SEED)
    n_classes, n_feat = len(GLOSSES), feature_dim(args.use_face)
    model = build_model(keras, n_feat, n_classes)
    model.summary()

    args.model_dir.mkdir(parents=True, exist_ok=True)
    model_path = args.model_dir / "sign_model.keras"
    gen = make_batch_generator(keras, train, n_classes, args.use_face, augment=True, seed=SEED)

    monitor = "val_accuracy" if val else "accuracy"
    callbacks = [
        keras.callbacks.ModelCheckpoint(str(model_path), monitor=monitor, save_best_only=True, mode="max"),
        keras.callbacks.EarlyStopping(monitor=monitor, mode="max", patience=EARLY_STOP_PATIENCE,
                                      restore_best_weights=True),
        keras.callbacks.ReduceLROnPlateau(monitor="val_loss" if val else "loss", factor=0.5,
                                          patience=10, min_lr=1e-5),
        keras.callbacks.CSVLogger(str(args.model_dir / "training_log.csv")),
    ]
    try:
        import tensorboard  # noqa: F401  (optional)
        callbacks.append(keras.callbacks.TensorBoard(log_dir=str(PROJECT_ROOT / "logs")))
    except ImportError:
        pass
    val_data = None
    if val:
        Xv, yv = to_arrays(val, args.use_face)
        val_data = (Xv, keras.utils.to_categorical(yv, n_classes))
    hist = model.fit(gen, validation_data=val_data, epochs=args.epochs, callbacks=callbacks, verbose=2)

    best_epoch = int(np.argmax(hist.history[monitor])) + 1
    print(f"\nBest epoch: {best_epoch}  best {monitor}: {max(hist.history[monitor]):.4f}")

    if args.retrain_all and val:
        print(f"\nRetraining from scratch on train+val signers for {best_epoch} epochs...")
        keras.utils.set_random_seed(SEED)
        model = build_model(keras, n_feat, n_classes)
        gen_all = make_batch_generator(keras, train + val, n_classes, args.use_face, True, SEED)
        model.fit(gen_all, epochs=best_epoch, verbose=2)
        model.save(str(model_path))
    elif not val:
        model.save(str(model_path))

    sign_secs = [len(trim_to_signing(s["raw"], s["aspect"])) / float(s.get("fps", 30.0)) for s in train]
    cfg = dict(glosses=GLOSSES, seq_len=SEQ_LEN, use_face=args.use_face, feature_dim=n_feat,
               backend=Counter(s["backend"] for s in train).most_common(1)[0][0],
               trim_mode="activity", rest_level=REST_LEVEL,
               median_sign_seconds=float(np.median(sign_secs)),
               max_sign_seconds=float(np.percentile(sign_secs, 95)),
               train_signers=sorted({s["signer"] for s in train}),
               val_signers=sorted({s["signer"] for s in val}),
               test_signers=sorted(args.test_signers), best_epoch=best_epoch,
               retrained_on_train_plus_val=bool(args.retrain_all and val))
    (args.model_dir / "config.json").write_text(json.dumps(cfg, indent=2))
    print(f"Saved model -> {model_path}\nSaved config -> {args.model_dir / 'config.json'}")
    print("Next:  python sign_pipeline.py evaluate")


def load_trained(model_dir: Path):
    cfg_path, model_path = model_dir / "config.json", model_dir / "sign_model.keras"
    if not cfg_path.exists() or not model_path.exists():
        sys.exit("No trained model found. Run:  python sign_pipeline.py train")
    cfg = json.loads(cfg_path.read_text())
    keras = import_keras()
    return keras.models.load_model(str(model_path)), cfg


def cmd_evaluate(args):
    from sklearn.metrics import accuracy_score, classification_report, confusion_matrix
    model, cfg = load_trained(args.model_dir)
    glosses = cfg["glosses"]
    samples = load_cache(args.cache_dir)
    test = [s for s in samples if s["signer"] in set(cfg["test_signers"])]
    if not test:
        sys.exit(f"No samples for test signers {cfg['test_signers']}")
    trim_mode = cfg.get("trim_mode", "hands")      # models trained before this option used "hands"
    X = np.stack([make_sample(s["raw"], s["aspect"], cfg["use_face"], trim_mode=trim_mode) for s in test])
    y = np.array([glosses.index(s["gloss"]) for s in test])
    prob = model.predict(X, verbose=0)
    pred = prob.argmax(1)
    top5 = np.mean([y[i] in np.argsort(prob[i])[-5:] for i in range(len(y))])

    lines = [f"TEST signers: {cfg['test_signers']}  (samples: {len(test)})",
             f"Top-1 accuracy: {accuracy_score(y, pred):.4f}",
             f"Top-5 accuracy: {top5:.4f}", ""]
    for sg in sorted({s["signer"] for s in test}):
        m = np.array([s["signer"] == sg for s in test])
        lines.append(f"  {sg}: top-1 = {accuracy_score(y[m], pred[m]):.4f}  (n={m.sum()})")
    labels = list(range(len(glosses)))
    lines += ["", classification_report(y, pred, labels=labels, target_names=glosses, zero_division=0)]
    cm = confusion_matrix(y, pred, labels=labels)
    confused = sorted(((cm[i, j], glosses[i], glosses[j]) for i in labels for j in labels
                       if i != j and cm[i, j] > 0), reverse=True)[:15]
    lines.append("Most frequent confusions (true -> predicted, count):")
    lines += [f"  {t} -> {p}: {c}" for c, t, p in confused] or ["  none"]
    lines.append("\nMisclassified videos:")
    lines += [f"  {s['file']}: true={glosses[y[i]]} pred={glosses[pred[i]]} ({prob[i].max():.2f})"
              for i, s in enumerate(test) if pred[i] != y[i]] or ["  none"]

    report = "\n".join(lines)
    print(report)
    args.report_dir.mkdir(parents=True, exist_ok=True)
    (args.report_dir / "test_report.txt").write_text(report)

    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    fig, ax = plt.subplots(figsize=(18, 16))
    ax.imshow(cm, cmap="Blues")
    ax.set_xticks(labels, glosses, rotation=90, fontsize=8)
    ax.set_yticks(labels, glosses, fontsize=8)
    ax.set_xlabel("Predicted")
    ax.set_ylabel("True")
    ax.set_title(f"Confusion matrix - test signers {', '.join(cfg['test_signers'])}")
    for i in labels:
        for j in labels:
            if cm[i, j]:
                ax.text(j, i, cm[i, j], ha="center", va="center", fontsize=6,
                        color="white" if cm[i, j] > cm.max() / 2 else "black")
    fig.tight_layout()
    fig.savefig(args.report_dir / "confusion_matrix.png", dpi=120)
    print(f"\nSaved {args.report_dir / 'test_report.txt'} and confusion_matrix.png")


class CameraReader:
    """Reads the camera in a background thread and always hands out the NEWEST frame.
    Without this, frames queue up inside OpenCV when processing is slower than the camera
    and the picture (and the recognition) lags further and further behind."""

    def __init__(self, cap):
        import threading
        self.cap, self.frame, self.ok, self.seq = cap, None, True, 0
        self.lock, self.new = threading.Lock(), threading.Event()
        self.t = threading.Thread(target=self._run, daemon=True)
        self.t.start()

    def _run(self):
        while self.ok:
            ok, frame = self.cap.read()
            with self.lock:
                self.ok, self.frame = ok, frame
                self.seq += 1
            self.new.set()

    def read(self):
        self.new.wait(2.0)
        self.new.clear()
        with self.lock:
            return self.ok, (None if self.frame is None else self.frame.copy())

    def stop(self):
        self.ok = False


def make_fast_predict(model):
    """model.predict() costs ~50 ms per call; calling the model directly costs a few ms."""
    import tensorflow as tf
    fn = tf.function(lambda x: model(x, training=False), reduce_retracing=True)

    def predict(x):
        return fn(tf.convert_to_tensor(x[None], dtype=tf.float32)).numpy()[0]
    return predict


def cmd_live(args):
    model, cfg = load_trained(args.model_dir)
    glosses, use_face = cfg["glosses"], cfg["use_face"]
    trim_mode = cfg.get("trim_mode", "hands")
    if trim_mode != "activity":
        print("NOTE: this model was trained with the older trimming. Re-run  python sign_pipeline.py train"
              "  (no need to extract again) so live segments match the training data.")
    backend = cfg["backend"]
    if pick_backend() != backend:
        print("WARNING: MediaPipe backend differs from the one used for extraction; accuracy may drop.")
        backend = pick_backend()
    rest = float(args.rest_level or cfg.get("rest_level", REST_LEVEL))
    max_secs = float(cfg.get("max_sign_seconds", 4.0)) * 1.5

    predict = make_fast_predict(model)
    predict(np.zeros((cfg["seq_len"], cfg["feature_dim"]), np.float32))   # warm-up

    is_file = not str(args.source).isdigit()
    cap = cv2.VideoCapture(args.source if is_file else int(args.source))
    if not cap.isOpened():
        sys.exit(f"Cannot open video source {args.source}")
    if not is_file:
        cap.set(cv2.CAP_PROP_BUFFERSIZE, 1)
    src_fps = cap.get(cv2.CAP_PROP_FPS) or 30.0
    src_fps = src_fps if 1 <= src_fps <= 240 else 30.0
    reader = None if is_file else CameraReader(cap)
    ex = HolisticExtractor(backend, hand_conf=args.hand_confidence, keep_face=args.draw_face)

    import time
    t0 = time.perf_counter()
    proc_fps, last_t = 15.0, t0
    pre = deque(maxlen=3)                # frames kept from just before a sign starts
    segment, signing, active_run, idle_run = [], False, 0, 0
    sentence, probs, last_word, status = [], None, None, "ready"
    frame_i = 0
    print("Sign with hands raised; lower your hands (or pause) to finish each sign.  q = quit, c = clear")
    try:
        while True:
            ok, frame = reader.read() if reader else cap.read()
            if not ok or frame is None:
                break
            frame = resize_frame(frame)
            aspect = frame.shape[1] / frame.shape[0]
            now = time.perf_counter()
            ts = frame_i * 1000.0 / src_fps if is_file else (now - t0) * 1000.0
            raw = ex.process(frame, ts)
            frame_i += 1
            dt = now - last_t
            last_t = now
            if dt > 0:
                proc_fps = 0.9 * proc_fps + 0.1 * (1.0 / dt)
            fps_now = src_fps if is_file else proc_fps

            active = bool(signing_activity(raw[None], aspect, rest)[0])
            end_frames = max(2, int(round(args.end_delay * fps_now)))
            finish = False
            if not signing:
                pre.append(raw)
                active_run = active_run + 1 if active else 0
                if active_run >= 2:
                    signing, segment, idle_run, status = True, list(pre), 0, "signing..."
            else:
                segment.append(raw)
                idle_run = 0 if active else idle_run + 1
                if idle_run >= end_frames or len(segment) > max_secs * fps_now:
                    finish = True
                elif args.preview and len(segment) % 4 == 0 and len(segment) >= 6:
                    probs = predict(make_sample(np.stack(segment), aspect, use_face, trim_mode=trim_mode))

            if finish:
                seg = np.stack(segment[:len(segment) - idle_run] if idle_run < len(segment) else segment)
                signing, active_run, segment, pre = False, 0, [], deque(maxlen=3)
                if len(seg) / fps_now >= args.min_sign:
                    probs = predict(make_sample(seg, aspect, use_face, trim_mode=trim_mode))
                    top = int(probs.argmax())
                    if probs[top] >= args.threshold:
                        word = glosses[top]
                        if word != last_word or args.allow_repeat:
                            sentence = (sentence + [word])[-8:]
                        last_word = word
                        status = f"{word} ({probs[top]:.2f})"
                        print(f"Recognised: {word} ({probs[top]:.2f})  [{len(seg) / fps_now:.1f}s sign]")
                    else:
                        status = f"not sure ({glosses[top]} {probs[top]:.2f})"
                else:
                    status = "ready"

            if args.no_display:
                continue
            image = frame.copy()
            draw_raw(image, raw, ex.face_xy)
            if args.mirror:
                image = cv2.flip(image, 1)
            h, w = image.shape[:2]
            cv2.rectangle(image, (0, 0), (w, 40), (245, 117, 16), -1)
            cv2.putText(image, " ".join(sentence), (5, 28), cv2.FONT_HERSHEY_SIMPLEX, 0.8,
                        (255, 255, 255), 2, cv2.LINE_AA)
            col = (0, 200, 0) if signing else (200, 200, 200)
            cv2.circle(image, (w - 20, 60), 10, col, -1)
            cv2.putText(image, f"{status}   {fps_now:.0f} fps", (5, h - 12), cv2.FONT_HERSHEY_SIMPLEX,
                        0.6, (255, 255, 255), 2, cv2.LINE_AA)
            if probs is not None:
                for k, ci in enumerate(np.argsort(probs)[::-1][:3]):
                    y0 = 55 + k * 32
                    cv2.rectangle(image, (0, y0), (int(probs[ci] * 250), y0 + 26), (16, 117, 245), -1)
                    cv2.putText(image, f"{glosses[ci]} {probs[ci]:.2f}", (5, y0 + 20),
                                cv2.FONT_HERSHEY_SIMPLEX, 0.6, (255, 255, 255), 2, cv2.LINE_AA)
            cv2.imshow("Sign recognition (q = quit, c = clear)", image)
            key = cv2.waitKey(1) & 0xFF
            if key == ord("q"):
                break
            if key == ord("c"):
                sentence, last_word, probs = [], None, None
    finally:
        if reader:
            reader.stop()
        ex.close()
        cap.release()
        if not args.no_display:
            cv2.destroyAllWindows()
    print("Final sentence:", " ".join(sentence))


# =============================================================================
# 7. CLI
# =============================================================================

def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--data-dir", type=Path, default=DATA_DIR)
    p.add_argument("--cache-dir", type=Path, default=CACHE_DIR)
    p.add_argument("--model-dir", type=Path, default=MODEL_DIR)
    p.add_argument("--report-dir", type=Path, default=REPORT_DIR)
    signer_list = lambda v: [signer_id(x) for x in v.split(",") if x.strip()]
    p.add_argument("--test-signers", type=signer_list, default=TEST_SIGNERS,
                   help="comma separated, e.g. S13,S14")
    p.add_argument("--val-signers", type=signer_list, default=VAL_SIGNERS,
                   help='comma separated; "" = no validation signer')
    sub = p.add_subparsers(dest="cmd", required=True)

    c = sub.add_parser("check", help="report what videos are present / missing")
    c.add_argument("--verify", action="store_true", help="also open every video")
    e = sub.add_parser("extract", help="extract MediaPipe keypoints from all videos")
    e.add_argument("--workers", type=int, default=max(1, (os.cpu_count() or 2) // 2))
    e.add_argument("--overwrite", action="store_true")
    e.add_argument("--backend", choices=["auto", "legacy", "tasks"], default="auto")
    e.add_argument("--hand-confidence", type=float, default=0.5,
                   help="use the same value here and in live mode")
    t = sub.add_parser("train", help="train on training signers, validate on val signers")
    t.add_argument("--epochs", type=int, default=MAX_EPOCHS)
    t.add_argument("--use-face", action="store_true", default=USE_FACE)
    t.add_argument("--no-retrain-all", dest="retrain_all", action="store_false",
                   help="do NOT retrain on train+val after finding the best epoch")
    sub.add_parser("evaluate", help="final evaluation on the held-out test signers")
    lv = sub.add_parser("live", help="real-time recognition")
    lv.add_argument("--source", default="0", help="camera index or path to a video file")
    lv.add_argument("--threshold", type=float, default=0.5,
                    help="minimum confidence to accept a sign")
    lv.add_argument("--end-delay", type=float, default=0.25,
                    help="seconds with hands lowered before the sign is classified")
    lv.add_argument("--min-sign", type=float, default=0.3, help="ignore movements shorter than this (s)")
    lv.add_argument("--rest-level", type=float, default=None,
                    help="how low the hands must be to count as 'resting' (default from training)")
    lv.add_argument("--preview", action="store_true", help="show running guesses while signing")
    lv.add_argument("--allow-repeat", action="store_true", help="allow the same word twice in a row")
    lv.add_argument("--hand-confidence", type=float, default=0.5,
                    help="lower (e.g. 0.3) = hands lost less often, but more wrong detections")
    lv.add_argument("--no-face", dest="draw_face", action="store_false", help="do not draw the face lines")
    lv.add_argument("--no-mirror", dest="mirror", action="store_false")
    lv.add_argument("--no-display", action="store_true")

    args = p.parse_args()
    {"check": cmd_check, "extract": cmd_extract, "train": cmd_train,
     "evaluate": cmd_evaluate, "live": cmd_live}[args.cmd](args)


if __name__ == "__main__":
    main()
