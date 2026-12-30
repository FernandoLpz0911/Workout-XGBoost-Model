import 'package:flutter/foundation.dart';
import 'package:repiq/models/body_measurement.dart';
import 'package:repiq/services/local_storage_service.dart';

/// Loads and mutates body-tracker readings (bodyweight, body fat %).
class BodyTrackerViewModel extends ChangeNotifier {
  final LocalStorageService _storage;

  List<BodyMeasurement> measurements = [];
  bool isLoading = true;

  BodyTrackerViewModel({LocalStorageService? storage})
    : _storage = storage ?? LocalStorageService() {
    _load();
  }

  Future<void> _load() async {
    measurements = await _storage.loadBodyMeasurements();
    isLoading = false;
    notifyListeners();
  }

  List<BodyMeasurement> forType(BodyMeasurementType type) =>
      measurements.where((m) => m.type == type).toList()
        ..sort((a, b) => a.date.compareTo(b.date));

  /// These return false when the phone could not save the change.
  Future<bool> addMeasurement(BodyMeasurementType type, double value) async {
    final reading = BodyMeasurement(
      date: DateTime.now(),
      type: type,
      value: value,
    );
    try {
      final id = await _storage.addBodyMeasurement(reading);
      measurements = [...measurements, reading.copyWith(id: id)];
    } catch (e) {
      debugPrint('Write failed: $e');
      return false;
    }
    notifyListeners();
    return true;
  }

  Future<bool> deleteMeasurement(BodyMeasurement m) async {
    try {
      await _storage.deleteBodyMeasurement(m.id!);
    } catch (e) {
      debugPrint('Write failed: $e');
      return false;
    }
    measurements = measurements.where((x) => x.id != m.id).toList();
    notifyListeners();
    return true;
  }
}
