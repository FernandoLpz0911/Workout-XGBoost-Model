"""Compare the XGBoost model with simple rules on sessions it has not seen.

Usage: python evaluate.py my_fitnotes_export.csv

The most recent sessions are held out and everything earlier is used for training.
A random split would let the model train on sessions later than the ones it is tested on.
"""

import argparse

import numpy as np
import pandas as pd

from pipeline import build_features, train_model


def time_split(dates: pd.Series, test_fraction: float) -> pd.Series:
    """Return a mask marking the newest sessions. No date falls on both sides."""
    cutoff = dates.sort_values().iloc[int(len(dates) * (1 - test_fraction))]
    return dates >= cutoff


def evaluate(uploaded_file, test_fraction: float = 0.2) -> pd.DataFrame:
    """Return the mean absolute 1RM error of the model and of each simple rule."""
    X, y, sessions = build_features(uploaded_file)
    is_test = time_split(sessions["Date"], test_fraction)
    # The rules need a previous session, so every method is scored on those rows only.
    has_previous = X["Previous_1RM"].notna()
    train, test = ~is_test & has_previous, is_test & has_previous
    if not train.any() or not test.any():
        raise ValueError("Not enough repeat sessions to hold some out for testing.")

    model = train_model(X[~is_test], y[~is_test])
    previous = X.loc[test, "Previous_1RM"]
    typical_gain = (y[train] - X.loc[train, "Previous_1RM"]).median()
    predictions = {
        "XGBoost": model.predict(X[test]),
        "Same as last session": previous,
        "Last session + typical gain": previous + typical_gain,
    }
    return pd.DataFrame(
        {
            "Method": list(predictions),
            "Mean abs. error": [np.abs(p - y[test]).mean() for p in predictions.values()],
            "Sessions": int(test.sum()),
        }
    ).sort_values("Mean abs. error", ignore_index=True)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("csv", help="FitNotes CSV export")
    parser.add_argument("--test-fraction", type=float, default=0.2)
    args = parser.parse_args()
    print(evaluate(args.csv, args.test_fraction).round(2).to_string(index=False))


if __name__ == "__main__":
    main()
