import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:safepulse_contract/safepulse_contract.dart';

abstract interface class PendingEmergencyRequestStore {
  Future<ApiRequest<Map<String, Object?>>?> read(String uid);
  Future<void> write(String uid, ApiRequest<Map<String, Object?>> request);
  Future<void> clear(String uid);
}

final pendingEmergencyRequestStoreProvider =
    Provider<PendingEmergencyRequestStore>(
      (ref) => const SecurePendingEmergencyRequestStore(),
    );

class SecurePendingEmergencyRequestStore
    implements PendingEmergencyRequestStore {
  const SecurePendingEmergencyRequestStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  String _key(String uid) => 'safepulse.pending_patient_sos.$uid';

  @override
  Future<ApiRequest<Map<String, Object?>>?> read(String uid) async {
    final serialized = await _storage.read(key: _key(uid));
    if (serialized == null) return null;
    final decoded = jsonDecode(serialized);
    if (decoded is! Map ||
        decoded['requestId'] is! String ||
        decoded['data'] is! Map) {
      throw const FormatException('Saved SOS request is invalid.');
    }
    final rawData = decoded['data'] as Map;
    final data = <String, Object?>{};
    for (final entry in rawData.entries) {
      if (entry.key is! String) {
        throw const FormatException('Saved SOS request is invalid.');
      }
      data[entry.key as String] = entry.value;
    }
    return ApiRequest<Map<String, Object?>>(
      requestId: decoded['requestId'] as String,
      data: data,
    );
  }

  @override
  Future<void> write(
    String uid,
    ApiRequest<Map<String, Object?>> request,
  ) => _storage.write(
    key: _key(uid),
    value: jsonEncode({
      'requestId': request.requestId,
      'data': request.data,
    }),
  );

  @override
  Future<void> clear(String uid) => _storage.delete(key: _key(uid));
}
