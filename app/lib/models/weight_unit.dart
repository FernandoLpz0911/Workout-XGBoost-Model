/// The user's preferred unit for *displaying* weight values. All sets and
/// body measurements are always stored internally in lbs; this only affects
/// presentation and how typed input is converted back to lbs.
enum WeightUnit { lbs, kg }

const kgPerLb = 0.45359237;

double lbsToDisplay(double lbs, WeightUnit unit) =>
    unit == WeightUnit.kg ? lbs * kgPerLb : lbs;

double displayToLbs(double value, WeightUnit unit) =>
    unit == WeightUnit.kg ? value / kgPerLb : value;

/// The number only, without needless zeros: "135", "137.5", "61.25".
String formatWeight(double lbs, WeightUnit unit) => lbsToDisplay(
  lbs,
  unit,
).toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');

String weightUnitLabel(WeightUnit unit) => unit == WeightUnit.kg ? 'kg' : 'lbs';
