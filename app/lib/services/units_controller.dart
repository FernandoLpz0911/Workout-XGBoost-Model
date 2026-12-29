import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:repiq/models/weight_unit.dart';

/// Persists and exposes the user's preferred weight display unit, defaulting
/// to [WeightUnit.lbs] until a saved preference loads.
class UnitsController extends ChangeNotifier {
  static const _prefsKey = 'weight_unit_v1';
  static const _stepKeys = {
    WeightUnit.lbs: 'weight_step_lbs_v1',
    WeightUnit.kg: 'weight_step_kg_v1',
  };

  static const stepChoices = {
    WeightUnit.lbs: [1.0, 2.5, 5.0],
    WeightUnit.kg: [0.5, 1.0, 1.25, 2.5],
  };

  final _steps = {WeightUnit.lbs: 2.5, WeightUnit.kg: 1.25};

  WeightUnit _unit = WeightUnit.lbs;
  WeightUnit get unit => _unit;
  String get label => weightUnitLabel(_unit);

  /// The smallest weight change the user's gym allows, in the current unit.
  /// Used by the + and - buttons and by the suggestions.
  double get step => _steps[_unit]!;
  double get stepLbs => toLbs(step);

  UnitsController() {
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_prefsKey);
    _unit = WeightUnit.values.asNameMap()[saved] ?? _unit;
    _stepKeys.forEach((unit, key) {
      _steps[unit] = prefs.getDouble(key) ?? _steps[unit]!;
    });
    notifyListeners();
  }

  Future<void> setUnit(WeightUnit u) async {
    if (u == _unit) return;
    _unit = u;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, u.name);
  }

  Future<void> setStep(double step) async {
    _steps[_unit] = step;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_stepKeys[_unit]!, step);
  }

  String format(double lbs) => formatWeight(lbs, _unit);
  double toDisplay(double lbs) => lbsToDisplay(lbs, _unit);
  double toLbs(double displayValue) => displayToLbs(displayValue, _unit);
}
