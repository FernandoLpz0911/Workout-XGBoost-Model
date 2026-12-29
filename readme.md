# RepIQ

[![CI](https://github.com/FernandoLpz0911/Workout-XGBoost-Model/actions/workflows/ci.yml/badge.svg)](https://github.com/FernandoLpz0911/Workout-XGBoost-Model/actions/workflows/ci.yml)

A workout log that suggests the weight and reps for your next session. It has two parts that work
without each other:

- Android app (Flutter): logs sets, charts progress, and suggests the next session with fixed
  rules. It works offline.
- Python API (FastAPI): trains one XGBoost model per person on their workout history and applies
  the same kind of rules on top of its prediction.

There is no account or cloud service. Each part keeps its data on the machine it runs on.

<p align="center"><img src="docs/screenshot.png" alt="RepIQ onboarding screen" width="300"></p>

## How a suggestion is made

1. Estimate strength. Every set is turned into an estimated one-rep max. The formula depends on the
   reps: Brzycki for 1-6, Epley for 7-11, Mayhew for 12 or more.
2. Read the notes. Keywords in set notes ("too heavy", "grip gave out") mark form problems, fatigue,
   drop sets and warm-ups.
3. Apply the rules in order. Form problems repeat the weight. A plateau (less than 2% gain in four
   sessions) drops it to 60%. Hitting the rep target adds weight. Otherwise the goal is more reps.
4. Check against predicted strength. If the target needs more than the person is predicted to have,
   the weight is lowered. Arms and shoulders have a stricter limit.

## Run the API

Needs Python 3.10 or newer.

```bash
git clone https://github.com/FernandoLpz0911/Workout-XGBoost-Model.git
cd Workout-XGBoost-Model
python -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
uvicorn api:app --reload --port 8080
```

Or with Docker, keeping trained models between restarts:

```bash
docker build -t repiq-api .
docker run -p 8080:8080 -v repiq-data:/app/models repiq-api
```

Train on a CSV exported from the FitNotes app, then ask for a suggestion:

```bash
curl -X POST http://localhost:8080/train \
  -H "X-User-ID: my-local-user" \
  -F "file=@my_fitnotes_export.csv"

curl -X POST http://localhost:8080/recommend \
  -H "X-User-ID: my-local-user" \
  -H "Content-Type: application/json" \
  -d '{"exercise": "Bench Press", "category": "Chest", "mode": "hypertrophy"}'
```

Training runs in the background. `GET /train/status` says when it is done, or what was wrong with the file.

`X-User-ID` is any name you pick, using letters, digits and `.` `_` `@` `-`. `mode` is `hypertrophy` or
`strength`. All endpoints are listed at `http://localhost:8080/docs`.

## Run the app

See [app/README.md](app/README.md).

## Is the model any good?

```bash
python evaluate.py my_fitnotes_export.csv
```

This trains on the older sessions and predicts the newest 20%. It prints the average error next to two
rules that need no model: "same as last session" and "last session plus the typical gain". If the model
does not beat them on your history, the rules are the better choice.

<!-- TODO(Fernando): run this on your own export and add the real table here, even if the model loses. -->

## Tests

```bash
pip install pytest pytest-cov httpx
pytest
```

CI also checks formatting and lint, and runs the Flutter tests. The models, the suggestion rules and the
storage code need at least 95% line coverage. Of the screens, only the logging screen has tests so far.

## Layout

- `api.py`: Endpoints
- `rules.py`: The suggestion rules
- `pipeline.py`: CSV parsing, features and training
- `evaluate.py`: Compares the model with simple rules on held-out sessions
- `app/`: Flutter app
- `tests/`: Python tests
