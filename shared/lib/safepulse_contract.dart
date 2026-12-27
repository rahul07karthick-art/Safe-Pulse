/// Wire contract shared by the Flutter patient and doctor clients.
enum EmergencyStatus {
  searching('SEARCHING'),
  accepted('ACCEPTED'),
  enRoute('EN_ROUTE'),
  arrived('ARRIVED'),
  completed('COMPLETED'),
  cancelled('CANCELLED'),
  noResponder('NO_RESPONDER');

  const EmergencyStatus(this.wireValue);
  final String wireValue;
}

enum EmergencyCategory {
  cardiac('CARDIAC'),
  chestPain('CHEST_PAIN'),
  stroke('STROKE'),
  allergicReaction('ALLERGIC_REACTION'),
  roadAccident('ROAD_ACCIDENT'),
  breathing('BREATHING'),
  other('OTHER');

  const EmergencyCategory(this.wireValue);
  final String wireValue;
}

class GeoPointInput {
  const GeoPointInput({
    required this.latitude,
    required this.longitude,
    this.accuracyM,
  });
  final double latitude;
  final double longitude;
  final double? accuracyM;

  Map<String, Object?> toJson() => {
    'latitude': latitude,
    'longitude': longitude,
    if (accuracyM != null) 'accuracyM': accuracyM,
  };
}

class ApiRequest<T> {
  const ApiRequest({required this.requestId, required this.data});
  final String requestId;
  final T data;

  Map<String, Object?> toJson(Object? Function(T) encode) => {
    'requestId': requestId,
    'data': encode(data),
  };
}

class ApiError {
  const ApiError({
    required this.code,
    required this.message,
    required this.retryable,
  });
  final String code;
  final String message;
  final bool retryable;
}

class ApiResponse<T> {
  const ApiResponse({required this.ok, this.data, this.error, this.serverTime});
  final bool ok;
  final T? data;
  final ApiError? error;
  final DateTime? serverTime;
}

/// Backend entry points are exposed as Firebase callable functions.
abstract interface class EmergencyApi {
  Future<ApiResponse<Map<String, Object?>>> createEmergency(
    ApiRequest<Map<String, Object?>> request,
  );
  Future<ApiResponse<Map<String, Object?>>> cancelEmergency(
    ApiRequest<Map<String, Object?>> request,
  );
  Future<ApiResponse<Map<String, Object?>>> acceptEmergency(
    ApiRequest<Map<String, Object?>> request,
  );
  Future<ApiResponse<Map<String, Object?>>> declineEmergency(
    ApiRequest<Map<String, Object?>> request,
  );
  Future<ApiResponse<Map<String, Object?>>> updateEmergencyStatus(
    ApiRequest<Map<String, Object?>> request,
  );
  Future<ApiResponse<Map<String, Object?>>> completeEmergency(
    ApiRequest<Map<String, Object?>> request,
  );
  Future<ApiResponse<Map<String, Object?>>> getEmergency(
    ApiRequest<Map<String, Object?>> request,
  );
  Future<ApiResponse<Map<String, Object?>>> listEmergencyInvitations(
    ApiRequest<Map<String, Object?>> request,
  );
  Future<ApiResponse<Map<String, Object?>>> setDoctorAvailability(
    ApiRequest<Map<String, Object?>> request,
  );
  Future<ApiResponse<Map<String, Object?>>> updateDoctorLocation(
    ApiRequest<Map<String, Object?>> request,
  );
  Future<ApiResponse<Map<String, Object?>>> updatePatientLocation(
    ApiRequest<Map<String, Object?>> request,
  );
  Future<ApiResponse<Map<String, Object?>>> getEmergencyETA(
    ApiRequest<Map<String, Object?>> request,
  );
}
