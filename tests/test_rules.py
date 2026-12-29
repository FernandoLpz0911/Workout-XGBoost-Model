import io
import json
from pathlib import Path

import pandas as pd
import pytest

from api import _sessions
from pipeline import STRENGTH_CATEGORIES, build_features
from rules import STRENGTH_NEEDED, Session, is_plateaued, one_rep_max, suggest

CASES = json.loads((Path(__file__).parents[1] / "shared" / "suggestion_cases.json").read_text())


def session(weight=100.0, reps=9.0, sets=3, **options):
    return Session(weight, reps, reps, sets, one_rep_max(weight, reps), **options)


def from_csv(case):
    """Read a shared case through the real CSV parser, as an upload would be."""
    rows = [
        {
            "Date": f"2026-01-{day:02}",
            "Exercise": "Lift",
            "Category": case["category"],
            "Weight": s[0],
            "Reps": s[1],
            "Comment": s[2] if len(s) > 2 else "",
        }
        for day, sets in enumerate(case["sessions"], start=1)
        for s in sets
    ]
    # The parser wants at least ten sets.
    rows += [{**rows[0], "Exercise": "Other", "Comment": ""}] * 10
    summary = build_features(io.StringIO(pd.DataFrame(rows).to_csv(index=False)))[2]
    return _sessions(summary[summary["Exercise"] == "Lift"])


@pytest.mark.parametrize("case", CASES["suggestions"], ids=lambda c: c["name"])
def test_shared_cases(case):
    result = suggest(from_csv(case), case["category"], case["mode"])
    expected = case["expect"]
    assert (result.kind, result.weight, result.reps, result.sets) == (
        expected["kind"],
        expected["weight"],
        expected["reps"],
        expected.get("sets"),
    )


@pytest.mark.parametrize(("weight", "reps", "expected"), CASES["one_rep_max"])
def test_shared_one_rep_max(weight, reps, expected):
    assert one_rep_max(weight, reps) == pytest.approx(expected, abs=0.01)


def test_one_more_rep_is_never_worth_less():
    values = [one_rep_max(100, reps) for reps in range(1, 40)]
    assert values == sorted(values)


@pytest.mark.parametrize(
    ("one_rms", "expected"),
    [
        ([50, 50, 51.5, 50], False),  # 3% on a light lift counts as progress
        ([400, 402, 404, 401], True),  # 1% on a heavy one does not
        ([400, 402, 409, 401], False),
        ([100, 100, 100], False),
        ([90, 100, 100, 100, 100], True),  # only the last four count
        ([0, 0, 0, 0], False),  # bodyweight has no estimate
    ],
)
def test_plateau_is_a_share_of_the_weight_lifted(one_rms, expected):
    assert is_plateaued(one_rms) is expected


@pytest.mark.parametrize("mode", ["hypertrophy", "strength"])
@pytest.mark.parametrize("start", [10.0, 45.0, 100.0, 315.0])
@pytest.mark.parametrize("strength", [1.1, 1.4, 2.0])
@pytest.mark.parametrize("has_model", [False, True])
def test_following_the_advice_never_spirals_down(mode, start, strength, has_model):
    """A lifter with a fixed one-rep max who does what the app says for 30 sessions."""
    one_rm = start * strength
    log = [session(start, 1 if strength < 1.2 else 6)]
    for _ in range(30):
        known = log[-1].one_rm if has_model else None
        advice = suggest(log, "Chest", mode, known)
        can_do = max(r for r in range(40) if one_rep_max(advice.weight, r) <= one_rm)
        reps = max(1, min(advice.reps, can_do))
        log.append(session(advice.weight, reps, advice.sets or 3))
        assert advice.weight >= 0.8 * max(s.weight for s in log)


def test_a_low_prediction_lowers_the_weight_but_not_by_much():
    assert suggest([session()], "Chest", predicted_1rm=117).weight == 87.5
    for bad_prediction in (20.0, -20.0):
        result = suggest([session()], "Chest", predicted_1rm=bad_prediction)
        assert (result.kind, result.weight) == ("lighter", 80.0)


def test_small_muscles_get_more_room():
    # 100 x 10 needs a one-rep max of 133. 118 is 89% of that.
    assert suggest([session()], "Chest", predicted_1rm=118).kind == "lighter"
    assert suggest([session()], "Biceps", predicted_1rm=118).kind == "more_reps"


def test_every_category_has_a_limit():
    assert STRENGTH_CATEGORIES == set(STRENGTH_NEEDED)


def test_notes_on_fatigue_and_trend():
    assert "fatigue" in suggest([session(fatigue=True)], "Chest").insights[0]
    rising = [session(100, 8), session(105, 9), session(110, 10)]
    assert "climbing" in suggest(rising, "Chest").insights[0]
    falling = [session(100, 9), session(95, 9), session(90, 9)]
    assert "falling" in suggest(falling, "Chest").insights[0]


def test_a_big_jump_waits_for_more_reps():
    # The next plate on a 20 lb lift is 12% more weight.
    result = suggest([session(20, 12)], "Chest", predicted_1rm=27.8)
    assert (result.kind, result.weight, result.reps) == ("more_reps", 20.0, 13)
