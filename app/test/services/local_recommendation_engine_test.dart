import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:repiq/models/recommendation_models.dart';
import 'package:repiq/models/workout_set.dart';
import 'package:repiq/services/local_recommendation_engine.dart';
import 'package:repiq/services/suggestions/one_rep_max.dart';

final _firstDay = DateTime(2026, 1, 1);

/// Three equal sets, or the given ones, [day] weeks after the first day.
List<WorkoutSet> day(
  int day,
  double weight,
  int reps, {
  int sets = 3,
  String exercise = 'Lift',
  String note = '',
}) => [
  for (var i = 0; i < sets; i++)
    WorkoutSet(
      date: _firstDay.add(Duration(days: day * 7, minutes: i)),
      exercise: exercise,
      category: 'Chest',
      weight: weight,
      reps: reps,
      comment: note,
    ),
];

Recommendation next(
  List<List<WorkoutSet>> days, {
  String exercise = 'Lift',
  TrainingMode mode = TrainingMode.hypertrophy,
  double plate = 2.5,
}) => LocalRecommendationEngine.recommend(
  exercise: exercise,
  allHistory: days.expand((d) => d).toList(),
  mode: mode,
  plate: plate,
);

Recommendation waves(List<List<WorkoutSet>> days, {int startedAt = 0}) =>
    LocalRecommendationEngine.recommend(
      exercise: 'Lift',
      allHistory: days.expand((d) => d).toList(),
      algorithm: ProgressionAlgorithm.plateauBreaker,
      plateauBreakerCycleStart: startedAt,
    );

void main() {
  final cases =
      jsonDecode(File('../shared/suggestion_cases.json').readAsStringSync())
          as Map<String, dynamic>;

  group('shared with the Python rules', () {
    for (final c in cases['suggestions'] as List) {
      test(c['name'], () {
        final history = <WorkoutSet>[];
        for (final (d, sets) in (c['sessions'] as List).indexed) {
          for (final (i, s) in (sets as List).indexed) {
            history.add(
              WorkoutSet(
                date: _firstDay.add(Duration(days: d, milliseconds: i)),
                exercise: 'Lift',
                category: c['category'],
                weight: (s[0] as num).toDouble(),
                reps: s[1],
                comment: s.length > 2 ? s[2] : '',
              ),
            );
          }
        }
        final rec = LocalRecommendationEngine.recommend(
          exercise: 'Lift',
          allHistory: history,
          mode: TrainingMode.values.byName(c['mode']),
        );
        final expected = c['expect'];
        expect(
          [rec.kind.id, rec.weight, rec.reps, rec.sets],
          [
            expected['kind'],
            expected['weight'],
            expected['reps'],
            expected['sets'],
          ],
        );
      });
    }

    for (final c in cases['one_rep_max'] as List) {
      test('one-rep max of ${c[0]} x ${c[1]}', () {
        expect(
          oneRepMax((c[0] as num).toDouble(), c[1]),
          closeTo(c[2] as num, 0.01),
        );
      });
    }
  });

  test('one more rep is never worth less', () {
    for (var reps = 1; reps < 40; reps++) {
      expect(oneRepMax(100, reps + 1), greaterThan(oneRepMax(100, reps)));
    }
  });

  group('following the advice for 30 sessions never spirals down', () {
    for (final mode in TrainingMode.values) {
      for (final start in [10.0, 45.0, 100.0, 315.0]) {
        for (final strength in [1.1, 1.4, 2.0]) {
          test('${mode.name}, $start lbs, strength x$strength', () {
            final log = [day(0, start, strength < 1.2 ? 1 : 6)];
            var best = start;
            for (var i = 1; i <= 30; i++) {
              final rec = next(log, mode: mode);
              if (rec.weight > best) best = rec.weight;
              expect(rec.weight, greaterThanOrEqualTo(0.8 * best));
              var reps = 1;
              while (reps < rec.reps &&
                  oneRepMax(rec.weight, reps + 1) <= start * strength) {
                reps++;
              }
              log.add(day(i, rec.weight, reps, sets: rec.sets ?? 3));
            }
          });
        }
      }
    }
  });

  group('any exercise', () {
    test('nothing logged yet', () {
      final rec = next([], mode: TrainingMode.strength);
      expect(rec.kind, SuggestionKind.newExercise);
      expect([rec.weight, rec.reps], [0, 5]);
      expect(rec.reason, isNotEmpty);
    });

    test('only warm-ups count as nothing logged', () {
      expect(
        next([day(0, 45, 10, note: 'Warm-up')]).kind,
        SuggestionKind.newExercise,
      );
    });

    test('other exercises are ignored', () {
      final rec = next([day(0, 100, 9), day(1, 300, 9, exercise: 'Squat')]);
      expect(rec.weight, 100);
    });

    test('sets from today do not change the suggestion', () {
      final now = DateTime.now();
      final today = WorkoutSet(
        date: now,
        exercise: 'Lift',
        category: 'Chest',
        weight: 200,
        reps: 12,
      );
      expect(
        next([
          day(0, 100, 9),
          [today],
        ]).weight,
        100,
      );
      expect(
        next([
          [today],
        ]).kind,
        SuggestionKind.addWeight,
      );
    });

    test('the weight step can be changed', () {
      const kg = 1 / 0.45359237;
      final rec = next([day(0, 60 * kg, 12)], plate: 2.5 * kg);
      expect(rec.weight, closeTo(62.5 * kg, 0.001));
    });

    test('fatigue and trend are mentioned', () {
      expect(
        next([day(0, 100, 9, note: 'grip gave out')]).note,
        contains('fatigue'),
      );
      expect(next([day(0, 100, 9, note: 'not tired')]).note, isEmpty);
      expect(
        next([day(0, 100, 8), day(1, 105, 9), day(2, 110, 10)]).note,
        contains('climbing'),
      );
      expect(
        next([day(0, 100, 9), day(1, 95, 9), day(2, 90, 9)]).note,
        contains('falling'),
      );
    });

    test('counts the days that matter', () {
      final history = [
        ...day(0, 100, 9),
        ...day(1, 45, 9, note: 'warm up'),
        ...day(2, 100, 9),
        ...day(3, 100, 9, exercise: 'Squat'),
      ];
      expect(
        LocalRecommendationEngine.qualifyingSessionCount('Lift', history),
        2,
      );
    });
  });

  group('plateau breaker', () {
    List<List<WorkoutSet>> flat(int n) => [
      for (var i = 0; i < n; i++) day(i, 100, 10),
    ];

    test('needs three sessions', () {
      expect(waves(flat(2)).kind, SuggestionKind.moreReps);
    });

    test('heavy, moderate, light, then heavy again', () {
      final plan = [for (var n = 3; n <= 6; n++) waves(flat(n))];
      expect([for (final r in plan) r.reps], [5, 10, 18, 5]);
      expect([for (final r in plan) r.weight], [110, 100, 67.5, 110]);
      expect(plan.map((r) => r.kind).toSet(), {SuggestionKind.wave});
    });

    test('starts at the heavy day when it is switched on', () {
      expect(waves(flat(10)).reps, 10);
      expect(waves(flat(10), startedAt: 10).reps, 5);
    });

    test('the heavy day stays below the estimated max', () {
      final rec = waves([day(0, 100, 5), day(1, 100, 5), day(2, 100, 3)]);
      expect(rec.weight, 87.5);
      expect(oneRepMax(rec.weight, 5), lessThan(oneRepMax(100, 3)));
    });

    test('ends when strength is up, without building on a light day', () {
      final rec = waves([
        day(0, 100, 8),
        day(1, 90, 10),
        day(2, 67.5, 18),
        day(3, 115, 8),
        day(4, 110, 10),
        day(5, 75, 18),
      ]);
      expect(rec.reason, contains('plateau is broken'));
      expect([rec.weight, rec.reps], [110, 11]);
    });

    test('form comes first', () {
      final rec = waves([...flat(3), day(3, 100, 10, note: 'sloppy')]);
      expect(rec.kind, SuggestionKind.form);
    });

    test('says so when it is not working', () {
      expect(waves(flat(11)).note, isNot(contains('Twelve')));
      expect(waves(flat(12)).note, contains('Twelve'));
    });
  });

  group('assisted machines', () {
    Recommendation assisted(double help, int reps, {String note = ''}) => next([
      day(0, help, reps, exercise: 'ASSISTED Dip', note: note),
    ], exercise: 'ASSISTED Dip');

    test('the rep target means less help', () {
      final rec = assisted(50, 12);
      expect(rec.kind, SuggestionKind.lessHelp);
      expect([rec.weight, rec.reps], [45, 8]);
      expect(assisted(2.5, 12).weight, 0);
    });

    test('one more rep at the same help', () {
      final rec = assisted(50, 9);
      expect(
        [rec.kind, rec.weight, rec.reps],
        [SuggestionKind.moreReps, 50, 10],
      );
    });

    test('no help needed', () {
      expect(assisted(0, 5).reps, 8);
      expect(assisted(0, 14).reps, 16);
    });

    test('form repeats the help', () {
      expect(assisted(50, 12, note: 'form is off').weight, 50);
    });

    test('the set with the least help counts', () {
      final rec = next([
        [
          ...day(0, 60, 8, sets: 2, exercise: 'Assisted Dip'),
          ...day(0, 40, 8, sets: 1, exercise: 'Assisted Dip'),
        ],
      ], exercise: 'Assisted Dip');
      expect(rec.weight, 40);
    });
  });
}
