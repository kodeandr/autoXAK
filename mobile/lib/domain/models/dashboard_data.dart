/// Dashboard data models

class ProgressData {
  final double savingsRubles;
  final int tripCount;
  final String ghostStatus;

  const ProgressData({
    required this.savingsRubles,
    required this.tripCount,
    required this.ghostStatus,
  });

  factory ProgressData.fromJson(Map<String, dynamic> json) {
    return ProgressData(
      savingsRubles: (json['savings_rubles'] as num?)?.toDouble() ?? 0.0,
      tripCount: json['trip_count'] as int? ?? 0,
      ghostStatus: json['ghost_status'] as String? ?? 'базовый лихач',
    );
  }
}

class VehicleInfo {
  final String id;
  final String make;
  final String model;
  final int? year;
  final double fuelConsumption;
  final double? massKg;
  final double? displacementL;
  final String? transmission;

  const VehicleInfo({
    required this.id,
    required this.make,
    required this.model,
    this.year,
    required this.fuelConsumption,
    this.massKg,
    this.displacementL,
    this.transmission,
  });

  String get displayName =>
      make.isEmpty || model.isEmpty ? 'Мой автомобиль' : '$make $model';
}
