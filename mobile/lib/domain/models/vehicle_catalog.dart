/// Live vehicle registry models — `GET /api/v1/vehicles/catalog`.
///
/// Every optional catalogue column is parsed leniently: the registry is seeded,
/// so any column may be `null` and must not crash the garage screen.
library;

class CatalogTrim {
  final String id;
  final String makeId;
  final String modelId;
  final String make;
  final String model;
  final String? bodyType;
  final String trim;
  final String fullName;
  final double? baseCityFuelRateL100km;
  final double? curbWeightKg;
  final double? engineDisplacementL;
  final String? drivetrainType;
  final String? transmissionType;
  final String? fuelRateSource;

  const CatalogTrim({
    required this.id,
    required this.makeId,
    required this.modelId,
    required this.make,
    required this.model,
    this.bodyType,
    required this.trim,
    required this.fullName,
    this.baseCityFuelRateL100km,
    this.curbWeightKg,
    this.engineDisplacementL,
    this.drivetrainType,
    this.transmissionType,
    this.fuelRateSource,
  });

  factory CatalogTrim.fromJson(Map<String, dynamic> json) {
    final make = json['make'] as String? ?? '';
    final model = json['model'] as String? ?? '';
    final badge =
        json['badge_name'] as String? ?? json['trim'] as String? ?? '';
    return CatalogTrim(
      id: json['id'] as String,
      makeId: json['make_id'] as String? ?? make,
      modelId: json['model_id'] as String? ?? model,
      make: make,
      model: model,
      bodyType: json['body_type'] as String?,
      trim: json['trim'] as String? ?? badge,
      fullName:
          json['full_name'] as String? ??
          [make, model, badge].where((part) => part.isNotEmpty).join(' '),
      baseCityFuelRateL100km: (json['base_city_fuel_rate_l100km'] as num?)
          ?.toDouble(),
      curbWeightKg: (json['curb_weight_kg'] as num?)?.toDouble(),
      engineDisplacementL: (json['engine_displacement_l'] as num?)?.toDouble(),
      drivetrainType: json['drivetrain_type'] as String?,
      transmissionType: json['transmission_type'] as String?,
      fuelRateSource: json['fuel_rate_source'] as String?,
    );
  }
}

/// The catalogue as the garage needs it: makes → models → trims, ids preserved.
class VehicleCatalog {
  final List<CatalogTrim> trims;

  const VehicleCatalog({required this.trims});

  factory VehicleCatalog.fromJson(Map<String, dynamic> json) {
    final raw = json['catalog'];
    final list = raw is List ? raw : const <dynamic>[];
    return VehicleCatalog(
      trims: list
          .whereType<Map<String, dynamic>>()
          .map(CatalogTrim.fromJson)
          .toList(),
    );
  }

  /// Make display names in registry order, de-duplicated by id.
  List<String> get makes {
    final seen = <String>{};
    return [
      for (final trim in trims)
        if (seen.add(trim.makeId)) trim.make,
    ];
  }

  String? makeIdOf(String make) {
    for (final trim in trims) {
      if (trim.make == make) return trim.makeId;
    }
    return null;
  }

  List<String> modelsFor(String makeId) {
    final seen = <String>{};
    return [
      for (final trim in trims)
        if (trim.makeId == makeId && seen.add(trim.modelId)) trim.model,
    ];
  }

  List<CatalogTrim> trimsFor(String makeId, String modelId) => [
    for (final trim in trims)
      if (trim.makeId == makeId && trim.modelId == modelId) trim,
  ];

  CatalogTrim? trimById(String trimId) {
    for (final trim in trims) {
      if (trim.id == trimId) return trim;
    }
    return null;
  }

  String? modelIdOf(String makeId, String model) {
    for (final trim in trims) {
      if (trim.makeId == makeId && trim.model == model) return trim.modelId;
    }
    return null;
  }
}
