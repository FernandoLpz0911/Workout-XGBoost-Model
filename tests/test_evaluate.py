"""Tests for evaluate.py."""

import io
import sys

import pandas as pd
import pytest

import evaluate as ev


def _history(sessions: int = 40) -> io.BytesIO:
    """One lift that gains exactly 1 kg per weekly session, always for 5 reps."""
    dates = pd.date_range("2025-01-01", periods=sessions, freq="7D")
    rows = [f"{d.date()},Squat,Legs,{100 + i},5," for i, d in enumerate(dates)]
    return io.BytesIO("\n".join(["Date,Exercise,Category,Weight,Reps,Comment", *rows]).encode())


def test_time_split_never_divides_a_date():
    dates = pd.Series(pd.to_datetime(["2025-01-01"] * 2 + ["2025-01-08"] * 3))
    assert ev.time_split(dates, 0.2).tolist() == [False, False, True, True, True]


def test_scores_every_method_on_the_held_out_sessions():
    result = ev.evaluate(_history()).set_index("Method")
    assert (result["Sessions"] == 8).all()
    # One kg on the bar at 5 reps is 1 / (1.0278 - 0.0278 * 5) kg of 1RM.
    gain = 1 / (1.0278 - 0.0278 * 5)
    assert result.loc["Same as last session", "Mean abs. error"] == pytest.approx(gain)
    assert result.loc["Last session + typical gain", "Mean abs. error"] == pytest.approx(0)
    # Trees cannot predict above the values they were trained on.
    assert result.loc["XGBoost", "Mean abs. error"] > gain


def test_needs_repeat_sessions():
    rows = [f"2025-01-{i + 1:02d},Lift {i},Legs,100,5," for i in range(12)]
    header = "Date,Exercise,Category,Weight,Reps,Comment"
    with pytest.raises(ValueError, match="repeat sessions"):
        ev.evaluate(io.BytesIO("\n".join([header, *rows]).encode()))


def test_command_line(tmp_path, monkeypatch, capsys):
    csv = tmp_path / "export.csv"
    csv.write_bytes(_history().getvalue())
    monkeypatch.setattr(sys, "argv", ["evaluate.py", str(csv)])
    ev.main()
    assert "Same as last session" in capsys.readouterr().out
