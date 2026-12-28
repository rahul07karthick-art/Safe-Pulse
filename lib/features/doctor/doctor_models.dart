import 'package:safepulse_contract/safepulse_contract.dart';

enum DoctorVerification { pending, verified, rejected }

class DoctorProfile {
  const DoctorProfile({
    required this.name,
    required this.registrationNumber,
    required this.specialization,
    required this.council,
  });

  final String name;
  final String registrationNumber;
  final String specialization;
  final String council;
}

class DoctorInvitation {
  const DoctorInvitation({
    required this.id,
    required this.category,
    required this.distanceM,
    required this.expiresAt,
    this.etaSeconds,
  });

  final String id;
  final String category;
  final num distanceM;
  final DateTime expiresAt;
  final num? etaSeconds;

  static DoctorInvitation? fromMap(Map<Object?, Object?> map) {
    final id = map['emergencyId'];
    final distance = map['distanceM'];
    final expiry = DateTime.tryParse(map['expiresAt']?.toString() ?? '');
    if (id is! String || id.isEmpty || distance is! num || expiry == null) {
      return null;
    }
    return DoctorInvitation(
      id: id,
      category: map['category']?.toString() ?? 'OTHER',
      distanceM: distance,
      expiresAt: expiry,
      etaSeconds: map['etaSeconds'] is num ? map['etaSeconds'] as num : null,
    );
  }
}

class DoctorCase {
  const DoctorCase({
    required this.id,
    required this.status,
    this.location,
    this.landmark,
    this.etaSeconds,
  });

  final String id;
  final String status;
  final GeoPointInput? location;
  final String? landmark;
  final num? etaSeconds;

  bool get isTerminal =>
      status == 'COMPLETED' ||
      status == 'CANCELLED' ||
      status == 'NO_RESPONDER';

  static DoctorCase? fromMap(String id, Map<String, Object?> map, {num? eta}) {
    final status = map['status'];
    if (status is! String) return null;
    final point = map['patientLocation'];
    GeoPointInput? location;
    if (point is Map && point['latitude'] is num && point['longitude'] is num) {
      final lat = (point['latitude'] as num).toDouble();
      final lng = (point['longitude'] as num).toDouble();
      if (lat.isFinite && lng.isFinite && lat.abs() <= 90 && lng.abs() <= 180) {
        location = GeoPointInput(latitude: lat, longitude: lng);
      }
    }
    final terminal =
        status == 'COMPLETED' ||
        status == 'CANCELLED' ||
        status == 'NO_RESPONDER';
    return DoctorCase(
      id: id,
      status: status,
      location: terminal ? null : location,
      landmark: terminal ? null : map['landmark']?.toString(),
      etaSeconds: terminal ? null : eta,
    );
  }
}
