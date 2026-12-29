"""Turn the last sessions and a predicted 1RM into the next weight and reps. No I/O, no model."""

from dataclasses import dataclass, field
from typing import Sequence

PLATE_STEP = 2.5
PLATEAU_GAIN = 0.02

# Smaller muscle groups are easier to injure, so they allow less room above the prediction.
SAFETY = {"Legs": 0.95, "Chest": 0.95, "Back": 0.95, "Shoulders": 0.90, "Arms": 0.85}


@dataclass(frozen=True)
class Mode:
    label: str
    graduate_at: int  # average reps that earn more weight
    restart_reps: int  # reps to aim for after adding weight
    too_few: int  # fewer average reps than this means the weight is not solid yet
    build_to: int
    push_to: int
    step: float


MODES = {
    "hypertrophy": Mode("HYPERTROPHY", 12, 10, 8, 10, 12, 2.5),
    "strength": Mode("STRENGTH", 6, 5, 3, 4, 6, 5.0),
}


@dataclass(frozen=True)
class LastSession:
    max_weight: float
    avg_reps: float
    form_issue: bool = False
    fatigue: bool = False


@dataclass
class Suggestion:
    weight: float
    reps: int
    status: str
    required_1rm: float = 0.0
    insights: list[str] = field(default_factory=list)


def required_1rm(weight: float, reps: int) -> float:
    """Epley: the 1RM someone needs to lift this weight for this many reps."""
    return weight * (1 + 0.0333 * reps)


def working_weight(one_rm: float, reps: int) -> float:
    """Epley the other way round, rounded to weights that can be loaded."""
    return round_to_plates(one_rm / (1 + 0.0333 * reps))


def round_to_plates(weight: float) -> float:
    return round(weight / PLATE_STEP) * PLATE_STEP


def is_plateaued(one_rms: Sequence[float]) -> bool:
    """True when the best of the last four sessions is under 2% above the first of them."""
    recent = list(one_rms)[-4:]
    if len(recent) < 4:
        return False
    gain = max(recent) - recent[0]
    return gain < PLATE_STEP if recent[0] <= 0 else gain / recent[0] < PLATEAU_GAIN


def _by_progress(last: LastSession, plateaued: bool, mode: Mode) -> Suggestion:
    weight = last.max_weight
    if last.form_issue:
        return Suggestion(weight, mode.restart_reps, "FORM FOCUS: Repeat weight to nail technique")
    if plateaued:
        return Suggestion(
            round_to_plates(weight * 0.6),
            15,
            "DELOAD: Plateau, back off to rebuild work capacity",
        )
    if last.avg_reps >= mode.graduate_at:
        return Suggestion(
            weight + mode.step, mode.restart_reps, f"{mode.label} PROGRESSION: Weight Increased"
        )
    if last.avg_reps < mode.too_few:
        return Suggestion(
            weight, mode.build_to, f"{mode.label} STABILIZATION: Build rep count first"
        )
    return Suggestion(weight, mode.push_to, f"{mode.label} VOLUME: Push for graduation threshold")


def suggest(
    last: LastSession,
    one_rms: Sequence[float],
    momentum: float,
    predicted_1rm: float,
    category: str,
    mode: str = "hypertrophy",
) -> Suggestion:
    """Suggest the next session. one_rms are the best 1RM of each session, oldest first."""
    plateaued = is_plateaued(one_rms)
    predicted_1rm = max(predicted_1rm, 0.0)  # the model can go below zero

    if last.max_weight == 0:
        result = Suggestion(working_weight(predicted_1rm, 8), 8, "NEW EXERCISE: Baseline")
        result.required_1rm = required_1rm(result.weight, result.reps)
    else:
        result = _by_progress(last, plateaued, MODES[mode])
        result.required_1rm = required_1rm(result.weight, result.reps)
        too_hard = predicted_1rm < result.required_1rm * SAFETY.get(category, 0.95)
        if too_hard and not plateaued:
            result.weight = working_weight(predicted_1rm, result.reps)
            result.status = "ML OVERRIDE: Fatigue, weight adjusted for safety"

    if last.form_issue:
        result.insights.append("Form issues logged last session, so prioritize technique today.")
    if plateaued:
        result.insights.append(
            "Less than 2% 1RM gain in 4 sessions. Deload to 60% to rebuild capacity."
        )
    if last.fatigue:
        result.insights.append("Fatigue logged last session. Consider a grip aid or extra rest.")
    if momentum < -2:
        result.insights.append("1RM declining. A deload or extra recovery may help.")
    elif momentum > 5:
        result.insights.append("Strong momentum, 1RM climbing consistently!")
    return result
