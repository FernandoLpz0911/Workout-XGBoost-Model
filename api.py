"""Workout ML: local FastAPI backend serving per-user XGBoost models.

Endpoints
---------
POST   /train             Retrain the user's XGBoost model from a CSV.
GET    /train/status      Say whether training is running, finished or failed.
GET    /exercises         List exercises from the user's training history.
POST   /recommend         Return a machine learning weight/rep target for a given exercise.
DELETE /delete-user-data  Wipe all locally stored model data for the user.

Pass the user's local identifier in the ``X-User-ID`` header.
No cloud credentials or authentication tokens are required.
"""

import io
import os
import re
import shutil
import threading
from typing import Literal, Optional

import joblib
import numpy as np
import pandas as pd
from fastapi import (
    BackgroundTasks,
    Depends,
    FastAPI,
    File,
    Header,
    HTTPException,
    UploadFile,
)
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel

from pipeline import run_pipeline
from rules import LastSession, suggest

app = FastAPI(title="Workout ML API")

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=False,
    allow_methods=["*"],
    allow_headers=["*"],
)

# Local directory where per-user model artifacts are stored.
# Override with MODEL_DIR env var (e.g. for Docker volumes).
_MODEL_DIR = os.getenv("MODEL_DIR", "./models")

_MAX_CSV_BYTES = 50 * 1024 * 1024  # 50 MB hard cap on training uploads

# In-process FIFO model cache. dict preserves insertion order (Python 3.7+)
# so next(iter(...)) reliably returns the oldest entry for eviction.
_CACHE_MAX = 50
_model_cache: dict[str, tuple] = {}

# Thread-safe set tracking users whose training job is currently running.
# Prevents overlapping retrains that would corrupt on-disk model files.
_training_lock = threading.Lock()
_training_in_progress: set[str] = set()

# Why each user's last training failed. Kept in memory only, so a restart clears it.
_training_errors: dict[str, str] = {}


# User IDs become directory names, so anything that could leave _MODEL_DIR is refused.
_UID_RE = re.compile(r"[A-Za-z0-9_-][A-Za-z0-9_.@-]{0,127}")


def _model_dir(uid: str) -> str:
    return os.path.join(_MODEL_DIR, uid)


def _evict_model_cache() -> None:
    """Drop the oldest cache entry when the cache is at capacity."""
    if len(_model_cache) >= _CACHE_MAX:
        oldest_uid = next(iter(_model_cache))
        del _model_cache[oldest_uid]


def _claim_training_slot(uid: str) -> bool:
    """Atomically check and claim the training slot for this user.

    Returns True if the slot was free and is now claimed, False if a
    training job for this user is already running.
    """
    with _training_lock:
        if uid in _training_in_progress:
            return False
        _training_in_progress.add(uid)
        return True


def _release_training_slot(uid: str) -> None:
    with _training_lock:
        _training_in_progress.discard(uid)


def _save_user_model(uid: str, model, feature_cols: list, session_summary: pd.DataFrame) -> None:
    """Persist model artifacts to disk and warm the in-process cache.

    Three files per user: the XGBoost model, the feature column list
    (needed to construct inference rows), and the session summary CSV
    (used to look up last-session stats at recommendation time).
    """
    path = _model_dir(uid)
    os.makedirs(path, exist_ok=True)
    joblib.dump(model, os.path.join(path, "xgb_model.joblib"))
    joblib.dump(feature_cols, os.path.join(path, "feature_cols.joblib"))
    session_summary.to_csv(os.path.join(path, "workout_summary.csv"), index=False)
    _evict_model_cache()
    _model_cache[uid] = (model, feature_cols, session_summary)


def _load_user_model(uid: str) -> tuple | None:
    """Return (model, feature_cols, session_summary) from cache or disk.

    Returns None if no model has been trained yet for this user.
    """
    if uid in _model_cache:
        return _model_cache[uid]

    path = _model_dir(uid)
    try:
        model = joblib.load(os.path.join(path, "xgb_model.joblib"))
        feature_cols = joblib.load(os.path.join(path, "feature_cols.joblib"))
        session_summary = pd.read_csv(
            os.path.join(path, "workout_summary.csv"),
            parse_dates=["Date"],
        )
        _evict_model_cache()
        _model_cache[uid] = (model, feature_cols, session_summary)
        return _model_cache[uid]
    except (
        OSError,
        ValueError,
        EOFError,
        KeyError,
        pd.errors.ParserError,
        pd.errors.EmptyDataError,
    ):
        return None


def get_uid(x_user_id: Optional[str] = Header(None)) -> str:
    """FastAPI dependency: extract the user ID from the X-User-ID header.

    Raises 401 if the header is absent; all routes require a user identity.
    Raises 400 if it is not safe to use as a directory name.
    """
    if not x_user_id:
        raise HTTPException(401, "Missing X-User-ID header.")
    if not _UID_RE.fullmatch(x_user_id):
        raise HTTPException(
            400, "X-User-ID may only use letters, digits, and . _ @ - and cannot start with a dot."
        )
    return x_user_id


def _run_train(uid: str, csv_bytes: bytes) -> None:
    """Run the ML pipeline and persist the result to disk.

    Runs as a FastAPI BackgroundTask so the HTTP response returns immediately.
    The training slot is always released when the job finishes.
    """
    try:
        model, feature_cols, session_summary = run_pipeline(io.BytesIO(csv_bytes))
        _save_user_model(uid, model, feature_cols, session_summary)
        _training_errors.pop(uid, None)
        print(f"Training complete for {uid}")
    except (
        ValueError,
        OSError,
        KeyError,
        TypeError,
        RuntimeError,
        pd.errors.ParserError,
        pd.errors.EmptyDataError,
    ) as exc:
        print(f"Training error for {uid}: {exc}")
        # ValueError is what the pipeline raises, with a message written for the user.
        _training_errors[uid] = (
            str(exc)
            if type(exc) is ValueError
            else "The CSV could not be read as a FitNotes export."
        )
    finally:
        _release_training_slot(uid)


@app.post("/train")
async def train_model(
    background_tasks: BackgroundTasks,
    file: UploadFile = File(...),
    uid: str = Depends(get_uid),
):
    """Accept a CSV upload and queue a background model retrain.

    Returns immediately with 200; training runs asynchronously.
    Returns 409 if a training job is already running for this user.
    """
    if not file.filename.endswith(".csv"):
        raise HTTPException(400, "Only CSV files are allowed.")

    if not _claim_training_slot(uid):
        raise HTTPException(409, "Training already in progress for this account.")

    try:
        csv_bytes = await file.read()
    except OSError as exc:
        _release_training_slot(uid)
        raise HTTPException(400, "Failed to read uploaded file.") from exc

    if len(csv_bytes) > _MAX_CSV_BYTES:
        _release_training_slot(uid)
        raise HTTPException(
            413,
            f"File too large. Maximum size is {_MAX_CSV_BYTES // (1024 * 1024)} MB.",
        )

    background_tasks.add_task(_run_train, uid, csv_bytes)
    return {"message": "Training started."}


@app.get("/train/status")
def get_training_status(uid: str = Depends(get_uid)):
    """Return training, failed (with the reason), ready or none.

    After a failed retrain the older model, if there is one, still answers /recommend.
    """
    if uid in _training_in_progress:
        return {"state": "training", "error": None}
    if uid in _training_errors:
        return {"state": "failed", "error": _training_errors[uid]}
    return {"state": "none" if _load_user_model(uid) is None else "ready", "error": None}


@app.get("/exercises")
def get_exercises(uid: str = Depends(get_uid)):
    """Return the user's exercise catalogue grouped by category."""
    assets = _load_user_model(uid)
    if assets is None:
        raise HTTPException(404, "No trained model. Upload CSV via /train.")
    _, _, session_summary = assets
    try:
        return session_summary.groupby("Category")["Exercise"].unique().apply(list).to_dict()
    except (KeyError, AttributeError, TypeError, ValueError) as exc:
        raise HTTPException(500, str(exc)) from exc


class WorkoutRequest(BaseModel):
    category: str
    exercise: str
    mode: Literal["hypertrophy", "strength"] = "hypertrophy"


def _momentum(one_rms) -> float:
    """Slope of the last three sessions, the same way pipeline.py computes RM_Momentum."""
    recent = list(one_rms)[-3:]
    if len(recent) < 2:
        return 0.0
    return float(np.polyfit(range(len(recent)), recent, 1)[0])


def _inference_row(req: WorkoutRequest, history: pd.DataFrame, feature_cols: list) -> pd.DataFrame:
    """One row with the columns the model was trained on, describing the next session.

    Exercise names with [, ] or < have no matching column, so they get a less exact prediction.
    """
    last = history.iloc[-1]
    days_since_last = max((pd.Timestamp.now().normalize() - last["Date"]).days, 0)
    values = {
        "Days_Since_Last": days_since_last,
        "Previous_1RM": last["Session_Max_1RM"],
        "Last_Avg_Reps": last["Avg_Reps"],
        "Prev_Volume_Load": last["Volume_Load"],
        "Prev_Rep_Consistency": last["Rep_Consistency"],
        "Prev_Form_Issue": last["Had_Form_Issue"],
        "Prev_Fatigue": last["Had_Fatigue"],
        "RM_Momentum": _momentum(history["Session_Max_1RM"]),
        f"Exercise_{req.exercise}": 1.0,
        f"Category_{req.category}": 1.0,
    }
    return pd.DataFrame([{col: float(values.get(col, 0.0)) for col in feature_cols}])


@app.post("/recommend")
def get_recommendation(req: WorkoutRequest, uid: str = Depends(get_uid)):
    """Suggest the next weight and reps for an exercise. The rules are in rules.py."""
    assets = _load_user_model(uid)
    if assets is None:
        raise HTTPException(404, "No trained model. Upload CSV via /train.")
    model, feature_cols, workout_summary = assets

    history = workout_summary[workout_summary["Exercise"] == req.exercise]
    if history.empty:
        raise HTTPException(404, "No data found for this exercise.")

    last = history.iloc[-1]
    predicted_1rm = float(model.predict(_inference_row(req, history, feature_cols))[0])
    suggestion = suggest(
        LastSession(
            max_weight=float(last["Max_Weight"]),
            avg_reps=float(last["Avg_Reps"]),
            form_issue=bool(last["Had_Form_Issue"]),
            fatigue=bool(last["Had_Fatigue"]),
        ),
        one_rms=history["Session_Max_1RM"].tolist(),
        momentum=_momentum(history["Session_Max_1RM"]),
        predicted_1rm=predicted_1rm,
        category=req.category,
        mode=req.mode,
    )
    return {
        "target_reps": suggestion.reps,
        "target_weight": float(suggestion.weight),
        "status": suggestion.status,
        "predicted_1rm": predicted_1rm,
        "required_1rm": float(suggestion.required_1rm),
        "notes_insight": " ".join(suggestion.insights),
    }


@app.delete("/delete-user-data")
def delete_user_data(uid: str = Depends(get_uid)):
    """Delete all locally stored model data for the user.

    Removes the on-disk model directory and the in-process cache entry.
    Best effort: always returns 200 so the client can proceed with cleanup.
    """
    _model_cache.pop(uid, None)
    _training_errors.pop(uid, None)
    shutil.rmtree(_model_dir(uid), ignore_errors=True)
    return {"message": "All user data deleted."}
