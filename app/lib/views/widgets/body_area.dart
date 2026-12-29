import 'package:flutter/material.dart';

/// A coarse grouping of categories, so the dots on a day keep one meaning.
enum BodyArea {
  upper('Upper body', Color(0xFF338CED), Color(0xFF257DE0)),
  lower('Legs and core', Color(0xFFE76624), Color(0xFFD95A1A)),
  other('Cardio and other', Color(0xFF00A888), Color(0xFF008F73));

  const BodyArea(this.label, this._onDark, this._onLight);
  final String label;
  final Color _onDark;
  final Color _onLight;

  static BodyArea of(String category) => switch (category) {
    'Back' ||
    'Biceps' ||
    'Triceps' ||
    'Arms' ||
    'Forearms' ||
    'Chest' ||
    'Shoulders' => upper,
    'Legs' || 'Core' || 'Abs' => lower,
    _ => other,
  };

  Color color(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? _onDark : _onLight;
}

/// One dot for each [BodyArea] trained, always in the same order.
class BodyAreaDots extends StatelessWidget {
  final Iterable<String> categories;
  final double size;
  const BodyAreaDots(this.categories, {super.key, this.size = 7});

  @override
  Widget build(BuildContext context) {
    final trained = categories.map(BodyArea.of).toSet();
    final areas = BodyArea.values.where(trained.contains);
    return Semantics(
      label: areas.map((a) => a.label).join(', '),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [for (final a in areas) _Dot(a, size)],
      ),
    );
  }
}

/// Says what each dot color means.
class BodyAreaLegend extends StatelessWidget {
  const BodyAreaLegend({super.key});

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.center,
    spacing: 16,
    runSpacing: 4,
    children: [
      for (final a in BodyArea.values)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _Dot(a, 8),
            const SizedBox(width: 4),
            Text(a.label, style: const TextStyle(fontSize: 13)),
          ],
        ),
    ],
  );
}

class _Dot extends StatelessWidget {
  final BodyArea area;
  final double size;
  const _Dot(this.area, this.size);

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    margin: const EdgeInsets.symmetric(horizontal: 1.5),
    decoration: BoxDecoration(
      color: area.color(context),
      shape: BoxShape.circle,
    ),
  );
}
