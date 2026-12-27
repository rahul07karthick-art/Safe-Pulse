import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:safepulse_contract/safepulse_contract.dart';

final emergencyApiProvider = Provider<EmergencyApi>((ref) {
  return FirebaseEmergencyApi(
    FirebaseFunctions.instanceFor(region: 'us-central1'),
  );
});

class FirebaseEmergencyApi implements EmergencyApi {
  FirebaseEmergencyApi(this._functions);

  final FirebaseFunctions _functions;

  Future<ApiResponse<Map<String, Object?>>> _call(
    String name,
    ApiRequest<Map<String, Object?>> request,
  ) async {
    try {
      final result = await _functions
          .httpsCallable(name)
          .call<Object?>(request.toJson((data) => data));
      final envelope = _asMap(result.data);
      final serverTime = _dateTime(envelope['serverTime']);

      if (envelope['ok'] == true) {
        if (envelope['data'] is! Map || serverTime == null) {
          return const ApiResponse(
            ok: false,
            error: ApiError(
              code: 'INVALID_RESPONSE',
              message: 'The service returned an invalid response.',
              retryable: false,
            ),
          );
        }

        return ApiResponse(
          ok: true,
          data: _asMap(envelope['data']),
          serverTime: serverTime,
        );
      }

      return ApiResponse(
        ok: false,
        error: envelope['ok'] == false
            ? _errorFromMap(_asMap(envelope['error']))
            : const ApiError(
                code: 'INVALID_RESPONSE',
                message: 'The service returned an invalid response.',
                retryable: false,
              ),
        serverTime: serverTime,
      );
    } on FirebaseFunctionsException catch (error) {
      final details = _asMap(error.details);
      final serverError = _asMap(details['error']);
      return ApiResponse(
        ok: false,
        error: ApiError(
          code: _stringOr(
            serverError['code'],
            error.code.toUpperCase().replaceAll('-', '_'),
          ),
          message: _stringOr(
            serverError['message'],
            error.message ?? 'The request failed.',
          ),
          retryable: serverError['retryable'] == true,
        ),
      );
    }
  }

  ApiError _errorFromMap(Map<String, Object?> error) => ApiError(
    code: _stringOr(error['code'], 'UNKNOWN_ERROR'),
    message: _stringOr(error['message'], 'The request failed.'),
    retryable: error['retryable'] == true,
  );

  Map<String, Object?> _asMap(Object? value) {
    if (value is! Map) return const {};
    return value.map<String, Object?>(
      (key, value) => MapEntry(key.toString(), value),
    );
  }

  String _stringOr(Object? value, String fallback) =>
      value is String ? value : fallback;

  DateTime? _dateTime(Object? value) =>
      value is String ? DateTime.tryParse(value) : null;

  @override
  Future<ApiResponse<Map<String, Object?>>> createEmergency(
    ApiRequest<Map<String, Object?>> request,
  ) => _call('createEmergency', request);

  @override
  Future<ApiResponse<Map<String, Object?>>> cancelEmergency(
    ApiRequest<Map<String, Object?>> request,
  ) => _call('cancelEmergency', request);

  @override
  Future<ApiResponse<Map<String, Object?>>> acceptEmergency(
    ApiRequest<Map<String, Object?>> request,
  ) => _call('acceptEmergency', request);

  @override
  Future<ApiResponse<Map<String, Object?>>> declineEmergency(
    ApiRequest<Map<String, Object?>> request,
  ) => _call('declineEmergency', request);

  @override
  Future<ApiResponse<Map<String, Object?>>> updateEmergencyStatus(
    ApiRequest<Map<String, Object?>> request,
  ) => _call('updateEmergencyStatus', request);

  @override
  Future<ApiResponse<Map<String, Object?>>> completeEmergency(
    ApiRequest<Map<String, Object?>> request,
  ) => _call('completeEmergency', request);

  @override
  Future<ApiResponse<Map<String, Object?>>> getEmergency(
    ApiRequest<Map<String, Object?>> request,
  ) => _call('getEmergency', request);

  @override
  Future<ApiResponse<Map<String, Object?>>> listEmergencyInvitations(
    ApiRequest<Map<String, Object?>> request,
  ) => _call('listEmergencyInvitations', request);

  @override
  Future<ApiResponse<Map<String, Object?>>> setDoctorAvailability(
    ApiRequest<Map<String, Object?>> request,
  ) => _call('setDoctorAvailability', request);

  @override
  Future<ApiResponse<Map<String, Object?>>> updateDoctorLocation(
    ApiRequest<Map<String, Object?>> request,
  ) => _call('updateDoctorLocation', request);

  @override
  Future<ApiResponse<Map<String, Object?>>> updatePatientLocation(
    ApiRequest<Map<String, Object?>> request,
  ) => _call('updatePatientLocation', request);

  @override
  Future<ApiResponse<Map<String, Object?>>> getEmergencyETA(
    ApiRequest<Map<String, Object?>> request,
  ) => _call('getEmergencyETA', request);
}
