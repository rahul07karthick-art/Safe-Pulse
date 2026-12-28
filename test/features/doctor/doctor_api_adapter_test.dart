import 'package:flutter_test/flutter_test.dart';
import 'package:safepulse/features/doctor/doctor_services.dart';
import 'package:safepulse_contract/safepulse_contract.dart';

typedef _Response = ApiResponse<Map<String, Object?>>;
typedef _Request = ApiRequest<Map<String, Object?>>;

class _FakeApi implements EmergencyApi {
  final calls = <String, Map<String, Object?>>{};

  Future<_Response> _record(
    String operation,
    _Request request,
    Map<String, Object?> result,
  ) async {
    calls[operation] = request.data;
    return ApiResponse(ok: true, data: result);
  }

  @override
  Future<_Response> listEmergencyInvitations(_Request request) =>
      _record('list', request, {
        'invitations': [
          {
            'emergencyId': 'sample',
            'category': 'OTHER',
            'distanceM': 850,
            'expiresAt': '2030-01-01T00:00:00Z',
          },
        ],
      });

  @override
  Future<_Response> acceptEmergency(_Request request) => _record(
    'accept',
    request,
    {'emergencyId': 'sample', 'status': 'ACCEPTED'},
  );

  @override
  Future<_Response> getEmergency(_Request request) => _record('get', request, {
    'status': 'ACCEPTED',
    'patientLocation': {'latitude': 12.97, 'longitude': 77.59},
    'landmark': 'Sample centre',
  });

  @override
  Future<_Response> getEmergencyETA(_Request request) =>
      _record('eta', request, {'etaSeconds': null});

  @override
  Future<_Response> updateEmergencyStatus(_Request request) =>
      _record('status', request, {'status': request.data['status']});

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('doctor adapter maps invitation and assigned response data', () async {
    final api = _FakeApi();
    final service = FirebaseDoctorService(api);
    final invitations = await service.invitations();
    expect(invitations.single.id, 'sample');
    expect(invitations.single.distanceM, 850);
    await service.accept(invitations.single.id);
    expect(api.calls['accept'], {'emergencyId': 'sample'});
    final response = await service.emergency('sample');
    expect(response.location?.latitude, 12.97);
    expect(response.landmark, 'Sample centre');
    expect(response.etaSeconds, isNull);
    await service.advance('sample', 'EN_ROUTE');
    expect(api.calls['status'], {
      'emergencyId': 'sample',
      'status': 'EN_ROUTE',
    });
  });
}
