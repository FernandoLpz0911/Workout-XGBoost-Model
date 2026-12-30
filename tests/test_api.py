"""Tests for api.py FastAPI endpoints.

Tests patch disk access where needed, so no real files are written.
"""

import os
import shutil
import tempfile
from unittest.mock import MagicMock, patch

import joblib
import pandas as pd
import pytest
import starlette.datastructures
from fastapi import HTTPException
from fastapi.testclient import TestClient

import api
from api import (
    _CACHE_MAX,
    _claim_training_slot,
    _evict_model_cache,
    _load_user_model,
    _model_cache,
    _release_training_slot,
    _run_train,
    _save_user_model,
    _training_errors,
    _training_in_progress,
    app,
    get_uid,
)
from rules import one_rep_max

# Override auth so every request provides UID without a real header.
app.dependency_overrides[get_uid] = lambda: "uid_test"

client = TestClient(app)

UID = "uid_test"


def _make_model_assets():
    """Return a minimal (model, feature_cols, summary) tuple."""
    model = MagicMock()
    model.predict.return_value = [150.0]
    feature_cols = [
        "Days_Since_Last",
        "Previous_1RM",
        "Last_Avg_Reps",
        "Prev_Volume_Load",
        "Prev_Rep_Consistency",
        "Prev_Form_Issue",
        "Prev_Fatigue",
        "RM_Momentum",
        "Exercise_Bench Press",
        "Category_Chest",
    ]
    summary = pd.DataFrame(
        {
            "Date": [pd.Timestamp("2026-01-05")],
            "Exercise": ["Bench Press"],
            "Category": ["Chest"],
            "Session_Max_1RM": [145.0],
            "Days_Since_Last": [7.0],
            "Max_Weight": [135.0],
            "Avg_Reps": [8.0],
            "Volume_Load": [3240.0],
            "Rep_Consistency": [0.9],
            "Work_Weight": [135.0],
            "Work_Sets": [3],
            "Work_Avg_Reps": [8.0],
            "Work_Min_Reps": [8.0],
            "Had_Form_Issue": [0],
            "Had_Fatigue": [0],
        }
    )
    return model, feature_cols, summary


def _inject_model(uid, assets):
    """Inject model assets directly into the in-process cache."""
    _model_cache[uid] = assets


@pytest.fixture(autouse=True)
def clear_state():
    """Reset in-process cache and training set between tests."""
    _model_cache.clear()
    _training_in_progress.clear()
    _training_errors.clear()
    yield
    _model_cache.clear()
    _training_in_progress.clear()
    _training_errors.clear()


class TestAuthDependency:
    def test_missing_header_raises_401(self):
        with pytest.raises(Exception) as exc_info:
            get_uid(None)
        assert exc_info.value.status_code == 401
        assert "Missing" in exc_info.value.detail

    def test_header_present_returns_uid(self):
        assert get_uid("alice") == "alice"

    @pytest.mark.parametrize("uid", ["..", "../../etc", "/etc", "a/b", "a\\b", ".", "a" * 129])
    def test_ids_that_could_leave_the_model_folder_are_refused(self, uid):
        with pytest.raises(HTTPException) as exc_info:
            get_uid(uid)
        assert exc_info.value.status_code == 400

    def test_delete_cannot_reach_outside_the_model_folder(self, tmp_path):
        outside = tmp_path / "outside"
        outside.mkdir()
        with patch.object(api, "_MODEL_DIR", str(tmp_path / "models")):
            with patch.dict(app.dependency_overrides, clear=True):
                response = client.delete("/delete-user-data", headers={"X-User-ID": "../outside"})
        assert response.status_code == 400
        assert outside.exists()


class TestTrainEndpoint:
    def test_rejects_non_csv_file(self):
        response = client.post(
            "/train",
            files={"file": ("data.json", b"{}", "application/json")},
        )
        assert response.status_code == 400
        assert "CSV" in response.json()["detail"]

    def test_accepts_csv_and_returns_200(self):
        with patch.object(api, "_run_train"):
            response = client.post(
                "/train",
                files={"file": ("data.csv", b"Date,Exercise\n2026-01-01,Squat", "text/csv")},
            )
        assert response.status_code == 200
        assert "Training started" in response.json()["message"]

    def test_rejects_oversized_csv(self):
        oversized = b"x" * (api._MAX_CSV_BYTES + 1)
        with patch.object(api, "_run_train"):
            response = client.post(
                "/train",
                files={"file": ("big.csv", oversized, "text/csv")},
            )
        assert response.status_code == 413
        assert "too large" in response.json()["detail"].lower()

    def test_returns_409_when_training_in_progress(self):
        _training_in_progress.add(UID)
        response = client.post(
            "/train",
            files={"file": ("data.csv", b"a,b\n1,2", "text/csv")},
        )
        assert response.status_code == 409

    def test_other_websites_cannot_read_the_api(self):
        response = client.get("/train/status", headers={"Origin": "https://example.com"})
        assert "access-control-allow-origin" not in response.headers

    def test_oversized_releases_slot(self):
        """Slot must be released even when the size check fails."""
        oversized = b"x" * (api._MAX_CSV_BYTES + 1)
        with patch.object(api, "_run_train"):
            client.post("/train", files={"file": ("big.csv", oversized, "text/csv")})
        assert UID not in _training_in_progress

    def test_file_read_error_releases_slot_and_returns_400(self):
        original = starlette.datastructures.UploadFile.read

        async def _fail(self, size=-1):
            raise IOError("disk error")

        starlette.datastructures.UploadFile.read = _fail
        try:
            response = client.post(
                "/train",
                files={"file": ("d.csv", b"a,b\n1,2", "text/csv")},
            )
            assert response.status_code == 400
            assert UID not in _training_in_progress
        finally:
            starlette.datastructures.UploadFile.read = original


class TestExercisesEndpoint:
    def test_returns_404_when_no_model(self):
        response = client.get("/exercises")
        assert response.status_code == 404

    def test_returns_grouped_exercises_when_model_exists(self):
        _inject_model(UID, _make_model_assets())
        response = client.get("/exercises")
        assert response.status_code == 200
        data = response.json()
        assert "Chest" in data
        assert "Bench Press" in data["Chest"]

    def test_returns_500_when_summary_missing_columns(self):
        model, feature_cols, _ = _make_model_assets()
        _inject_model(UID, (model, feature_cols, pd.DataFrame({"WrongCol": [1]})))
        assert client.get("/exercises").status_code == 500


class TestRecommendEndpoint:
    def test_returns_404_when_no_model(self):
        response = client.post(
            "/recommend",
            json={"exercise": "Bench Press", "category": "Chest"},
        )
        assert response.status_code == 404

    def test_returns_404_for_unknown_exercise(self):
        _inject_model(UID, _make_model_assets())
        response = client.post(
            "/recommend",
            json={"exercise": "Leg Press", "category": "Legs"},
        )
        assert response.status_code == 404

    def test_returns_recommendation_for_known_exercise(self):
        _inject_model(UID, _make_model_assets())
        response = client.post(
            "/recommend",
            json={"exercise": "Bench Press", "category": "Chest"},
        )
        assert response.status_code == 200
        body = response.json()
        assert "target_reps" in body
        assert "target_weight" in body
        assert body["reason"]
        assert "predicted_1rm" in body

    def test_recommendation_fields_are_correct_types(self):
        _inject_model(UID, _make_model_assets())
        body = client.post(
            "/recommend",
            json={"exercise": "Bench Press", "category": "Chest"},
        ).json()
        assert isinstance(body["target_reps"], int)
        assert isinstance(body["target_weight"], float)
        assert isinstance(body["predicted_1rm"], float)
        assert isinstance(body["kind"], str)
        assert isinstance(body["notes_insight"], str)

    def test_strength_mode_accepted(self):
        _inject_model(UID, _make_model_assets())
        body = client.post(
            "/recommend",
            json={"exercise": "Bench Press", "category": "Chest", "mode": "strength"},
        ).json()
        assert body["target_reps"] == 5

    def test_unknown_mode_is_refused(self):
        response = client.post(
            "/recommend",
            json={"exercise": "Bench Press", "category": "Chest", "mode": "invalid"},
        )
        assert response.status_code == 422

    def test_model_sees_the_rest_since_the_last_session(self):
        model, feature_cols, summary = _make_model_assets()
        summary["Date"] = pd.Timestamp.now().normalize() - pd.Timedelta(days=30)
        _inject_model(UID, (model, feature_cols, summary))
        client.post("/recommend", json={"exercise": "Bench Press", "category": "Chest"})
        row = model.predict.call_args.args[0].iloc[0]
        assert row["Days_Since_Last"] == 30
        assert row["Previous_1RM"] == 145.0
        assert row["Exercise_Bench Press"] == 1.0


class TestModelCache:
    def test_evict_removes_oldest_entry(self):
        for i in range(_CACHE_MAX):
            _model_cache[f"uid_{i}"] = (MagicMock(), [], MagicMock())

        assert len(_model_cache) == _CACHE_MAX
        _evict_model_cache()
        assert len(_model_cache) == _CACHE_MAX - 1
        assert "uid_0" not in _model_cache

    def test_evict_no_op_when_under_limit(self):
        _model_cache["only_one"] = (MagicMock(), [], MagicMock())
        _evict_model_cache()
        assert "only_one" in _model_cache


class TestTrainingSlot:
    def test_claim_returns_true_when_free(self):
        assert _claim_training_slot("u1") is True
        assert "u1" in _training_in_progress

    def test_claim_returns_false_when_taken(self):
        _training_in_progress.add("u2")
        assert _claim_training_slot("u2") is False

    def test_release_removes_uid(self):
        _training_in_progress.add("u3")
        _release_training_slot("u3")
        assert "u3" not in _training_in_progress

    def test_release_no_op_when_not_present(self):
        _release_training_slot("ghost")  # must not raise


class TestSaveUserModel:
    def test_saves_to_disk_and_warms_cache(self):
        tmp = tempfile.mkdtemp()
        try:
            with patch.object(api, "_MODEL_DIR", tmp):
                model = {"w": 1.0}
                fc = ["Days_Since_Last"]
                summary = pd.DataFrame({"Exercise": ["X"], "Category": ["Y"]})
                _save_user_model("uid_s", model, fc, summary)

            assert "uid_s" in _model_cache
            assert os.path.exists(os.path.join(tmp, "uid_s", "xgb_model.joblib"))
            assert os.path.exists(os.path.join(tmp, "uid_s", "feature_cols.joblib"))
            assert os.path.exists(os.path.join(tmp, "uid_s", "workout_summary.csv"))
        finally:
            shutil.rmtree(tmp, ignore_errors=True)


class TestLoadUserModel:
    def test_returns_cached_value_on_hit(self):
        assets = _make_model_assets()
        _inject_model("uid_c", assets)
        assert _load_user_model("uid_c") is assets

    def test_loads_from_disk_on_cache_miss(self):
        tmp = tempfile.mkdtemp()
        try:
            uid = "uid_disk"
            path = os.path.join(tmp, uid)
            os.makedirs(path)

            model = {"w": 2.0}
            fc = ["Days_Since_Last"]
            summary = pd.DataFrame({"Date": ["2026-01-01"], "Exercise": ["X"]})
            joblib.dump(model, os.path.join(path, "xgb_model.joblib"))
            joblib.dump(fc, os.path.join(path, "feature_cols.joblib"))
            summary.to_csv(os.path.join(path, "workout_summary.csv"), index=False)

            with patch.object(api, "_MODEL_DIR", tmp):
                result = _load_user_model(uid)

            assert result is not None
            loaded_model, loaded_fc, _ = result
            assert loaded_model == model
            assert loaded_fc == fc
            assert uid in _model_cache
        finally:
            shutil.rmtree(tmp, ignore_errors=True)

    def test_returns_none_when_no_model_on_disk(self):
        with patch.object(api, "_MODEL_DIR", "/nonexistent/path"):
            assert _load_user_model("uid_missing") is None


class TestRunTrainDirect:
    def _summary(self):
        return pd.DataFrame({"Exercise": ["X"], "Category": ["Y"]})

    def test_success_saves_model_and_releases_slot(self):
        _training_in_progress.add("uid_t")
        with (
            patch("api.run_pipeline", return_value=({"m": 1}, ["col"], self._summary())),
            patch("api._save_user_model"),
        ):
            _run_train("uid_t", b"a,b\n1,2")

        assert "uid_t" not in _training_in_progress

    def test_failure_releases_slot(self):
        _training_in_progress.add("uid_tf")
        with patch("api.run_pipeline", side_effect=ValueError("bad csv")):
            _run_train("uid_tf", b"garbage")

        assert "uid_tf" not in _training_in_progress


class TestTrainingStatus:
    def _status(self):
        return client.get("/train/status").json()

    def _upload(self, content):
        client.post("/train", files={"file": ("d.csv", content, "text/csv")})

    def test_none_before_training(self):
        assert self._status() == {"state": "none", "error": None}

    def test_training_while_the_job_runs(self):
        _training_in_progress.add(UID)
        assert self._status()["state"] == "training"

    def test_ready_when_there_is_a_model(self):
        _inject_model(UID, _make_model_assets())
        assert self._status()["state"] == "ready"

    def test_failed_says_what_is_wrong_with_the_file(self):
        self._upload(b"Date,Exercise\n2026-01-01,Squat")
        status = self._status()
        assert status["state"] == "failed"
        assert "missing required columns: Category, Reps, Weight" in status["error"]

    def test_failed_hides_internal_errors(self):
        self._upload(b"")
        assert self._status()["error"] == "The CSV could not be read as a FitNotes export."

    def test_a_later_success_clears_the_error(self):
        _training_errors[UID] = "old"
        with (
            patch("api.run_pipeline", return_value=_make_model_assets()),
            patch("api._save_user_model"),
        ):
            _run_train(UID, b"")
        assert UID not in _training_errors


class TestDeleteUserDataEndpoint:
    def test_returns_200(self):
        response = client.delete("/delete-user-data")
        assert response.status_code == 200
        assert "deleted" in response.json()["message"].lower()

    def test_evicts_model_cache(self):
        _inject_model(UID, _make_model_assets())
        client.delete("/delete-user-data")
        assert UID not in _model_cache

    def test_deletes_model_directory(self):
        tmp = tempfile.mkdtemp()
        uid_dir = os.path.join(tmp, UID)
        os.makedirs(uid_dir)
        try:
            with patch.object(api, "_MODEL_DIR", tmp):
                client.delete("/delete-user-data")
            assert not os.path.exists(uid_dir)
        finally:
            shutil.rmtree(tmp, ignore_errors=True)

    def test_no_error_when_directory_missing(self):
        with patch.object(api, "_MODEL_DIR", "/nonexistent/path"):
            assert client.delete("/delete-user-data").status_code == 200


class TestRecommendLogic:
    """The rules have their own tests. These check what the endpoint passes in and out."""

    def _post(self, sessions=1, predicted=300.0, **columns):
        model, feature_cols, summary = _make_model_assets()
        model.predict.return_value = [predicted]
        summary = pd.concat([summary] * sessions, ignore_index=True).assign(**columns)
        _inject_model(UID, (model, feature_cols, summary))
        return client.post("/recommend", json={"exercise": "Bench Press", "category": "Chest"})

    def test_more_reps(self):
        body = self._post().json()
        assert (body["kind"], body["target_weight"], body["target_reps"]) == ("more_reps", 135.0, 9)
        assert body["target_sets"] is None
        assert body["required_1rm"] == pytest.approx(one_rep_max(135, 9))

    def test_all_earlier_sessions_are_used(self):
        body = self._post(sessions=4).json()
        assert (body["kind"], body["target_weight"], body["target_sets"]) == ("deload", 122.5, 2)

    def test_prediction_is_used(self):
        assert self._post(predicted=140.0).json()["kind"] == "lighter"

    def test_notes_are_used(self):
        assert self._post(Had_Form_Issue=1).json()["kind"] == "form"
        assert "fatigue" in self._post(Had_Fatigue=1).json()["notes_insight"]

    def test_a_model_from_an_older_version_asks_for_the_csv_again(self):
        model, feature_cols, summary = _make_model_assets()
        _inject_model(UID, (model, feature_cols, summary.drop(columns="Work_Weight")))
        response = client.post("/recommend", json={"exercise": "Bench Press", "category": "Chest"})
        assert response.status_code == 409
        assert "Upload the CSV again" in response.json()["detail"]
