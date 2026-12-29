import pytest

from rules import LastSession, is_plateaued, suggest


def next_session(weight=100.0, reps=9.0, one_rms=(130.0,), predicted=500.0, **options):
    last = LastSession(weight, reps, options.pop("form_issue", False))
    return suggest(last, one_rms, 0.0, predicted, options.pop("category", "Chest"), **options)


@pytest.mark.parametrize(
    ("one_rms", "expected"),
    [
        ([50, 50, 51.5, 50], False),  # 3% on a light lift counts as progress
        ([400, 402, 404, 401], True),  # 1% on a heavy one does not
        ([400, 402, 409, 401], False),
        ([100, 100, 100], False),
        ([90, 100, 100, 100, 100], True),  # only the last four count
        ([0, 0, 0, 0], True),
    ],
)
def test_plateau_is_a_share_of_the_weight_lifted(one_rms, expected):
    assert is_plateaued(one_rms) is expected


def test_form_comes_before_a_plateau():
    result = next_session(one_rms=[130.0] * 4, form_issue=True)
    assert result.status.startswith("FORM FOCUS")
    assert result.weight == 100.0


def test_smaller_muscles_have_their_own_limit():
    # 100 x 12 needs a 1RM of 140. A prediction of 125 is 89% of that.
    assert next_session(predicted=125, category="Chest").status.startswith("ML OVERRIDE")
    assert "VOLUME" in next_session(predicted=125, category="Arms").status


def test_weight_is_never_negative():
    assert next_session(predicted=-20.0).weight == 0.0
    assert next_session(weight=0.0, predicted=-20.0).weight == 0.0


def test_override_can_be_loaded_with_real_plates():
    assert next_session(predicted=101.3).weight % 2.5 == 0
