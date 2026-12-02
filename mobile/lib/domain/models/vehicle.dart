/// Vehicle catalog and profile domain models
class VehicleTrim {
  final String id;
  final String badgeName;
  final double? fuelRateL100km;
  final double? massKg;

  const VehicleTrim({
    required this.id,
    required this.badgeName,
    this.fuelRateL100km,
    this.massKg,
  });
}

class VehicleModel {
  final String id;
  final String name;
  final List<VehicleTrim> trims;

  const VehicleModel({
    required this.id,
    required this.name,
    required this.trims,
  });
}

class VehicleMake {
  final String id;
  final String name;
  final List<VehicleModel> models;

  const VehicleMake({
    required this.id,
    required this.name,
    required this.models,
  });
}

/// User's saved vehicle profile from /api/v1/users/{id}/profile
class VehicleProfile {
  final String? carId;
  final String? carName;
  final double? fuelConsumption; // city l/100km

  const VehicleProfile({this.carId, this.carName, this.fuelConsumption});

  bool get isConfigured =>
      carId != null &&
      carId!.isNotEmpty &&
      fuelConsumption != null &&
      fuelConsumption! > 0;
}
