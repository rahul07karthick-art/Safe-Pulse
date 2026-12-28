import 'dart:convert';
import 'dart:math';

import 'package:geolocator/geolocator.dart';
import 'package:safepulse_contract/safepulse_contract.dart';

import 'doctor_models.dart';

class DoctorFailure implements Exception {
  const DoctorFailure(this.message);
  final String message;
}

abstract interface class DoctorService {
  Future<List<DoctorInvitation>> invitations();
  Future<void> availability(bool available);
  Future<void> publishLocation(GeoPointInput location);
  Future<void> accept(String id);
  Future<void> decline(String id);
  Future<DoctorCase> emergency(String id);
  Future<void> advance(String id, String status);
}

abstract interface class DoctorLocationService {
  Future<void> requestPermission();
  Future<GeoPointInput> current();
  Stream<GeoPointInput> watch();
}

class DeviceDoctorLocation implements DoctorLocationService {
  GeoPointInput _point(Position p) => GeoPointInput(
    latitude: p.latitude,
    longitude: p.longitude,
    accuracyM: p.accuracy,
  );

  @override
  Future<void> requestPermission() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw const DoctorFailure('Turn on device location to become available.');
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      throw const DoctorFailure(
        'Location permission is required. Check device settings if permission was denied permanently.',
      );
    }
  }

  @override
  Future<GeoPointInput> current() async => _point(
    await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: Duration(seconds: 20),
      ),
    ),
  );

  @override
  Stream<GeoPointInput> watch() => Geolocator.getPositionStream(
    locationSettings: const LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 15,
    ),
  ).map(_point);
}

/// Adapter for the shared callable client. Mutation retries retain their ID.
class FirebaseDoctorService implements DoctorService {
  FirebaseDoctorService(this.api);
  final EmergencyApi api;
  final _pending = <String, String>{};
  final _random = Random();

  String _id() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  Future<Map<String, Object?>> _call(
    String operation,
    Future<ApiResponse<Map<String, Object?>>> Function(
      ApiRequest<Map<String, Object?>>,
    )
    call,
    Map<String, Object?> data, {
    bool mutation = false,
  }) async {
    final key = '$operation:${jsonEncode(data)}';
    final id = mutation ? _pending.putIfAbsent(key, _id) : _id();
    final result = await call(ApiRequest(requestId: id, data: data));
    if (result.ok && result.data != null) {
      if (mutation) _pending.remove(key);
      return result.data!;
    }
    final code = result.error?.code;
    final uncertain =
        code == 'UNAVAILABLE' ||
        code == 'DEADLINE_EXCEEDED' ||
        code == 'INTERNAL' ||
        code == 'UNKNOWN';
    if (mutation && result.error?.retryable == false && !uncertain) {
      _pending.remove(key);
    }
    throw DoctorFailure(
      result.error?.message ?? 'The request could not be completed.',
    );
  }

  @override
  Future<List<DoctorInvitation>> invitations() async {
    final data = await _call('list', api.listEmergencyInvitations, {});
    final list = data['invitations'];
    if (list is! List) {
      throw const DoctorFailure('Invalid invitation response.');
    }
    return [
      for (final item in list)
        if (item is Map) ?DoctorInvitation.fromMap(item),
    ];
  }

  @override
  Future<void> availability(bool available) async {
    await _call('availability', api.setDoctorAvailability, {
      'available': available,
    }, mutation: true);
  }

  @override
  Future<void> publishLocation(GeoPointInput location) async {
    await _call('location', api.updateDoctorLocation, {
      'location': location.toJson(),
    }, mutation: true);
  }

  @override
  Future<void> accept(String id) async {
    await _call('accept', api.acceptEmergency, {
      'emergencyId': id,
    }, mutation: true);
  }

  @override
  Future<void> decline(String id) async {
    await _call('decline', api.declineEmergency, {
      'emergencyId': id,
    }, mutation: true);
  }

  @override
  Future<DoctorCase> emergency(String id) async {
    final data = await _call('get', api.getEmergency, {'emergencyId': id});
    num? eta;
    try {
      final result = await _call('eta', api.getEmergencyETA, {
        'emergencyId': id,
      });
      if (result['etaSeconds'] is num) eta = result['etaSeconds'] as num;
    } catch (_) {
      // ETA is optional. The case remains usable without it.
    }
    final value = DoctorCase.fromMap(id, data, eta: eta);
    if (value == null) throw const DoctorFailure('Invalid emergency response.');
    return value;
  }

  @override
  Future<void> advance(String id, String status) async {
    if (status == 'COMPLETED') {
      await _call('complete', api.completeEmergency, {
        'emergencyId': id,
      }, mutation: true);
    } else {
      await _call('status', api.updateEmergencyStatus, {
        'emergencyId': id,
        'status': status,
      }, mutation: true);
    }
  }
}
