"""Turn the last sessions into the next weight and reps. No I/O, no model.

The app has the same rules in Dart. Both run shared/suggestion_cases.json in their tests.
"""

import math
from dataclasses import dataclass, field
from typing import Optional, Sequence

PLATE = 2.5
PLATEAU_GAIN = 0.02
PLATEAU_SESSIONS = 4

# A deload is one session with fewer sets at a slightly lower weight.
DELOAD_WEIGHT = 0.9
DELOAD_VOLUME = 0.7

# How much of the needed strength someone must have before the weight is lowered. One plate
# is a big share of a curl and a small share of a squat, so small muscles get more room.
STRENGTH_NEEDED = {
    "Legs": 0.95,
    "Chest": 0.95,
    "Back": 0.95,
    "Core": 0.95,
    "Abs": 0.95,
    "Shoulders": 0.90,
    "Arms": 0.85,
    "Biceps": 0.85,
    "Triceps": 0.85,
    "Forearms": 0.85,
}
LOWEST_CUT = 0.8


def one_rep_max(weight: float, reps: float) -> float:
    """Estimate a one-rep max from one set.

    Brzycki up to 10 reps, where it meets Epley, and Mayhew from 15. In between, Epley and
    Mayhew are mixed. Switching at once made 12 reps worth less than 11.
    """
    if reps <= 0:
        return 0.0
    if reps <= 10:
        return weight / (1.0278 - 0.0278 * reps)
    epley = weight * (1 + 0.0333 * reps)
    mayhew = 100 * weight / (52.2 + 41.9 * math.exp(-0.055 * reps))
    share = max(0.0, min((reps - 11) / 4, 1.0))
    return (1 - share) * epley + share * mayhew


@dataclass(frozen=True)
class Mode:
    add_weight_at: int  # average reps that earn more weight
    restart_reps: int  # reps to aim for after adding weight
    plates: int  # how many plate steps to add


MODES = {"hypertrophy": Mode(12, 10, 1), "strength": Mode(6, 5, 2)}


@dataclass(frozen=True)
class Session:
    """One exercise on one day. The weight is the one most sets were done at."""

    weight: float
    avg_reps: float
    min_reps: float
    sets: int
    one_rm: float
    form_issue: bool = False
    fatigue: bool = False

    @property
    def volume(self) -> float:
        return self.weight * self.avg_reps * self.sets


@dataclass
class Suggestion:
    weight: float
    reps: int
    kind: str
    reason: str
    sets: Optional[int] = None
    insights: list[str] = field(default_factory=list)

    @property
    def required_1rm(self) -> float:
        """The one-rep max needed to lift this weight for this many reps."""
        return one_rep_max(self.weight, self.reps)


def _round(value: float) -> int:
    """Halves go up. Python's own round() sends 2.5 to 2, which the app does not."""
    return math.floor(value + 0.5)


def _to_plates(weight: float) -> float:
    return _round(weight / PLATE) * PLATE


def slope(values: Sequence[float]) -> float:
    """Least-squares slope of the last three values."""
    recent = list(values)[-3:]
    if len(recent) < 2:
        return 0.0
    return (recent[-1] - recent[0]) / (len(recent) - 1)


def is_plateaued(one_rms: Sequence[float]) -> bool:
    """True when the best of the last four sessions is under 2% above the first of them."""
    recent = list(one_rms)[-PLATEAU_SESSIONS:]
    if len(recent) < PLATEAU_SESSIONS or recent[0] <= 0:
        return False
    return max(recent) / recent[0] - 1 < PLATEAU_GAIN


def _needs_deload(training: Sequence[Session]) -> bool:
    return is_plateaued([s.one_rm for s in training]) and not training[-1].form_issue


def _is_deload(session: Session, before: Session) -> bool:
    if session.weight > before.weight:
        return False
    return session.weight < before.weight or session.volume <= DELOAD_VOLUME * before.volume


def since_deload(sessions: Sequence[Session]) -> tuple[list[Session], Optional[Session]]:
    """Return the sessions since the last deload, and what came right before that deload.

    Without this a deload looks like one more flat session, so the advice would be to
    deload again from the lighter weight, and again after that.
    """
    training: list[Session] = []
    before = None
    for session in sessions:
        if training and _needs_deload(training) and _is_deload(session, training[-1]):
            before, training = training[-1], []
        else:
            training.append(session)
    return training, before


def _plan(training: Sequence[Session], before: Optional[Session], mode: Mode) -> Suggestion:
    if not training:
        return Suggestion(
            before.weight,
            min(mode.restart_reps, _round(before.avg_reps)),
            "come_back",
            "The easy session is done, so go back to your usual weight.",
        )
    last = training[-1]
    if last.form_issue:
        return Suggestion(
            last.weight,
            mode.restart_reps,
            "form",
            "Your notes mention form, so repeat the weight and get it clean.",
        )
    if last.weight == 0:
        more = _round(last.avg_reps) + (2 if last.avg_reps >= mode.add_weight_at else 1)
        return Suggestion(0.0, more, "bodyweight", "No added weight, so aim for more reps.")
    if _needs_deload(training):
        return Suggestion(
            _to_plates(last.weight * DELOAD_WEIGHT),
            min(mode.restart_reps, _round(last.avg_reps)),
            "deload",
            "No real gain in four sessions. Do one easy session, then come back to your usual weight.",
            sets=math.ceil(last.sets / 2),
        )
    if last.min_reps < 0.5 * last.avg_reps:
        return Suggestion(
            last.weight,
            mode.restart_reps,
            "rep_drop",
            "Your reps fell a lot between sets, so keep the weight and even them out.",
        )
    if last.avg_reps >= mode.add_weight_at:
        return Suggestion(
            last.weight + mode.plates * PLATE,
            mode.restart_reps,
            "add_weight",
            f"You averaged {_round(last.avg_reps)} reps, so add weight.",
        )
    goal = min(mode.add_weight_at, _round(last.avg_reps) + 1)
    return Suggestion(
        last.weight,
        goal,
        "more_reps",
        f"You averaged {_round(last.avg_reps)} reps. Add weight once you reach {mode.add_weight_at}.",
    )


def suggest(
    sessions: Sequence[Session],
    category: str,
    mode: str = "hypertrophy",
    predicted_1rm: Optional[float] = None,
) -> Suggestion:
    """Suggest the next session from all earlier ones, oldest first.

    A target above the predicted one-rep max is lowered. The app has no prediction, so it
    has no such step.
    """
    training, before = since_deload(sessions)
    result = _plan(training, before, MODES[mode])
    momentum = slope([s.one_rm for s in training])
    last = sessions[-1]

    if (
        predicted_1rm is not None
        and result.kind in ("add_weight", "more_reps")
        and predicted_1rm < result.required_1rm * STRENGTH_NEEDED.get(category, 0.95)
    ):
        lowered = _to_plates(predicted_1rm / one_rep_max(1, result.reps))
        result.weight = max(lowered, _to_plates(LOWEST_CUT * last.weight))
        result.kind = "lighter"
        result.reason = "That target looks too heavy right now, so the weight is lower."
        if result.weight >= last.weight:
            result.weight = last.weight
            result.reps = _round(last.avg_reps) + 1
            result.kind = "more_reps"
            result.reason = "The next weight is still a big jump, so add a rep first."

    if last.fatigue:
        result.insights.append(
            "You noted fatigue last time. A grip aid or an extra rest day may help."
        )
    if momentum < -2:
        result.insights.append("Your estimated max has been falling.")
    elif momentum > 5:
        result.insights.append("Your estimated max is climbing.")
    return result
