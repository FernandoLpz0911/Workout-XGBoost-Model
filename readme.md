# RepIQ

[![CI](https://github.com/FernandoLpz0911/Workout-XGBoost-Model/actions/workflows/ci.yml/badge.svg)](https://github.com/FernandoLpz0911/Workout-XGBoost-Model/actions/workflows/ci.yml)

A workout log that suggests the weight and reps for your next session. It has two parts that work
without each other:

- Android app (Flutter): logs sets, charts progress, and suggests the next session with fixed
  rules. It works offline.
- Python API (FastAPI): trains one XGBoost model per person on their workout history and applies
  the same kind of rules on top of its prediction.

There is no account or cloud service. Each part keeps its data on the machine it runs on.

<p align="center"><img src="docs/logging.png" alt="Logging a bench press set, with the suggestion and the last session on top" width="300"></p>

## How a suggestion is made

1. Estimate strength. Every set is turned into an estimated one-rep max: Brzycki up to 10 reps, Mayhew
   from 15, and a mix in between so that one more rep always counts for more.
2. Read the notes. Words like "too heavy" or "grip gave out" mark form problems and fatigue. Warm-ups
   and drop sets are left out.
3. Apply the rules in order. Form problems repeat the weight. Less than 2% gain in four sessions means
   one easy session. Reaching the rep target adds weight. Otherwise the goal is one more rep.
4. In the API only, compare the target with the predicted strength and lower the weight if it is too much.

The easy session (a deload) is half the sets at 90% of the weight, then back to the usual weight. The first
version dropped to 60% and had no memory of doing so. The light session looked like one more flat one, so
a simulated lifter who followed every suggestion from 100 lbs was sent to 60, 35, 20 and in the end 5. Each rule had
passed its own test. Now the rules keep track of the last deload, and a test follows the advice for 30
sessions. In a [2023 study](https://pmc.ncbi.nlm.nih.gov/articles/PMC10511399/) every coach on the panel agreed
that a deload can mean fewer sets, and most said the weight can stay high. The exact numbers here, half and
90%, do not come from the study.

The app and the API each have a copy of the rules, one in Dart and one in Python. Both test suites run the
cases in `shared/suggestion_cases.json`, so changing one copy alone fails CI.

## Run the API

Needs Python 3.12 or 3.13. The API has no login, so run it only on your own computer.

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
docker run -p 127.0.0.1:8080:8080 -v repiq-data:/app/models repiq-api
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
storage code need at least 95% line coverage. The logging, history and calendar screens have tests too.

## Layout

- `api.py`: Endpoints
- `rules.py`: The suggestion rules
- `pipeline.py`: CSV parsing, features and training
- `evaluate.py`: Compares the model with simple rules on held-out sessions
- `shared/`: Suggestion cases that both parts are tested with
- `app/`: Flutter app
- `tests/`: Python tests
