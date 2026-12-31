import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:safepulse_contract/safepulse_contract.dart';

import 'package:safepulse/core/api/firebase_emergency_api.dart';
import 'package:safepulse/features/auth/auth_providers.dart';
import 'package:safepulse/features/patient/patient_home_screen.dart';
import 'package:safepulse/features/patient/pending_emergency_request_store.dart';

void main() {
  testWidgets('denied GPS shows fallback and does not create a request', (
    tester,
  ) async {
    final api = _FakeApi();
    await tester.pumpWidget(
      _app(
        api: api,
        location: _FakeLocation()..deny = true,
        store: _MemoryStore(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('SOS'));
    await tester.pumpAndSettle();

    expect(api.created, isEmpty);
    expect(
      find.textContaining('call official emergency services now'),
      findsOneWidget,
    );
  });

  testWidgets('disabled GPS explains the problem and does not create a request', (
    tester,
  ) async {
    final api = _FakeApi();
    await tester.pumpWidget(
      _app(
        api: api,
        location: _FakeLocation()..gpsDisabled = true,
        store: _MemoryStore(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('SOS'));
    await tester.pumpAndSettle();

    expect(api.created, isEmpty);
    expect(find.textContaining('Turn on location services'), findsOneWidget);
  });

  testWidgets('uncertain SOS retry reuses the saved ID and payload', (
    tester,
  ) async {
    final api = _FakeApi()..failFirstCreate = true;
    final store = _MemoryStore();
    await tester.pumpWidget(
      _app(api: api, location: _FakeLocation(), store: store),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('SOS'));
    await tester.pumpAndSettle();
    expect(api.created, hasLength(1));
    expect(store.request, isNotNull);

    await tester.tap(find.text('Retry same SOS'));
    await tester.pumpAndSettle();
    expect(api.created, hasLength(2));
    expect(api.created[1].requestId, api.created[0].requestId);
    expect(api.created[1].data, api.created[0].data);
    expect(api.created[0].data['category'], 'OTHER');
    expect(find.text('Emergency status'), findsOneWidget);
  });

  testWidgets('rapid SOS taps create only one request', (tester) async {
    final api = _FakeApi();
    await tester.pumpWidget(
      _app(api: api, location: _FakeLocation(), store: _MemoryStore()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('SOS'));
    await tester.tap(find.text('SOS'), warnIfMissed: false);
    await tester.pumpAndSettle();

    expect(api.created, hasLength(1));
  });
}

Widget _app({
  required _FakeApi api,
  required _FakeLocation location,
  required _MemoryStore store,
}) => ProviderScope(
  overrides: [
    firebaseAuthProvider.overrideWithValue(_FakeAuth()),
    emergencyApiProvider.overrideWithValue(api),
    patientLocationServiceProvider.overrideWithValue(location),
    pendingEmergencyRequestStoreProvider.overrideWithValue(store),
  ],
  child: const MaterialApp(home: PatientHomeScreen()),
);

class _FakeAuth implements FirebaseAuth {
  @override
  User? get currentUser => _FakeUser();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeUser implements User {
  @override
  String get uid => 'patient-test-uid';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeLocation implements PatientLocationService {
  bool deny = false;
  bool gpsDisabled = false;

  @override
  Future<Position> getCurrentPosition() async {
    if (deny) throw const PermissionDeniedException('denied');
    if (gpsDisabled) throw const LocationServiceDisabledException();
    return Position(
      longitude: 77.5946,
      latitude: 12.9716,
      timestamp: DateTime.utc(2026),
      accuracy: 12,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );
  }
}

class _MemoryStore implements PendingEmergencyRequestStore {
  ApiRequest<Map<String, Object?>>? request;

  @override
  Future<ApiRequest<Map<String, Object?>>?> read(String uid) async => request;

  @override
  Future<void> write(String uid, ApiRequest<Map<String, Object?>> value) async {
    request = value;
  }

  @override
  Future<void> clear(String uid) async => request = null;
}

class _FakeApi implements EmergencyApi {
  final List<ApiRequest<Map<String, Object?>>> created = [];
  bool failFirstCreate = false;

  @override
  Future<ApiResponse<Map<String, Object?>>> getEmergency(
    ApiRequest<Map<String, Object?>> request,
  ) async => const ApiResponse(ok: true, data: {'status': 'SEARCHING'});

  @override
  Future<ApiResponse<Map<String, Object?>>> createEmergency(
    ApiRequest<Map<String, Object?>> request,
  ) async {
    created.add(request);
    if (failFirstCreate && created.length == 1) {
      return const ApiResponse(
        ok: false,
        error: ApiError(
          code: 'UNAVAILABLE',
          message: 'Unavailable',
          retryable: true,
        ),
      );
    }
    return const ApiResponse(
      ok: true,
      data: {'emergencyId': 'emergency-test-id', 'status': 'SEARCHING'},
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
