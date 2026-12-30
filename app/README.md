# RepIQ app

The Android half of [RepIQ](../readme.md), written in Flutter. Workouts are stored in SQLite on the
phone, and suggestions come from fixed rules in `lib/services/suggestions/`, so it works offline.

- Log: Pick an exercise and save sets
- History: Sets grouped by day and exercise
- Progress: Charts of estimated one-rep max, top weight and volume
- Settings: CSV import and export, full backup, units, weight step, theme, and clearing data

Every change is written to the phone before the screen shows it. If that fails, the app says so and your
entry stays in the form.

It also has a rest timer that alerts you in the background, and a separate progression mode for exercises
that have stalled.

## Run it

Needs the Flutter SDK (3.8.1 or newer) and an Android device or emulator.

```bash
cd app
flutter pub get
flutter run
flutter test
```

`flutter build apk --release` writes the APK to `build/app/outputs/flutter-apk/`.

To bring in FitNotes history, open Settings, tap Import CSV and pick the file. Importing the same file
twice does not duplicate sets. The CSV only has sets. Save Full Backup makes a file that also has body readings,
day notes and exercise settings.

## Layout

- `lib/views/`: Screens and widgets
- `lib/viewmodels/`: State shared between screens (Provider)
- `lib/services/`: SQLite storage, suggestions, rest timer, notifications, sharing
- `lib/models/`: Data classes
- `test/`: Tests, in the same structure as `lib/`
