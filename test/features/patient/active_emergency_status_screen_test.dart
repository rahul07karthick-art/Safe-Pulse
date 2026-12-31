import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:safepulse_contract/safepulse_contract.dart';

import 'package:safepulse/core/api/firebase_emergency_api.dart';
import 'package:safepulse/features/patient/active_emergency_status_screen.dart';

void main() {
  testWidgets('shows the no responder status returned by the service', (tester) async {
    final api = _StatusApi()..status = 'NO_RESPONDER';
    await tester.pumpWidget(_app(api));
    await tester.pumpAndSettle();
    expect(find.text('No responder found'), findsOneWidget);
    expect(find.text('NO_RESPONDER'), findsOneWidget);
  });

  testWidgets('confirms cancellation and refreshes status', (tester) async {
    final api = _StatusApi();
    await tester.pumpWidget(_app(api));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel emergency request'));
    await tester.pumpAndSettle();
    expect(find.text('Cancel this emergency?'), findsOneWidget);
    await tester.tap(find.text('Cancel request'));
    await tester.pumpAndSettle();
    expect(api.cancelCalls, 1);
    expect(find.text('Emergency cancelled'), findsOneWidget);
  });

  testWidgets('uncertain cancellation retry reuses the same request ID', (
    tester,
  ) async {
    final api = _StatusApi()..failFirstCancel = true;
    await tester.pumpWidget(_app(api));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Cancel emergency request'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel request'));
    await tester.pumpAndSettle();
    expect(api.cancelRequestIds, hasLength(1));
    expect(find.text('Searching for a responder'), findsOneWidget);

    await tester.tap(find.text('Cancel emergency request'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel request'));
    await tester.pumpAndSettle();

    expect(api.cancelRequestIds, hasLength(2));
    expect(api.cancelRequestIds[1], api.cancelRequestIds[0]);
    expect(find.text('Emergency cancelled'), findsOneWidget);
  });
}

Widget _app(_StatusApi api) => ProviderScope(
  overrides: [emergencyApiProvider.overrideWithValue(api)],
  child: const MaterialApp(
    home: ActiveEmergencyStatusScreen(
      emergencyId: 'emergency-test-id',
      status: 'SEARCHING',
    ),
  ),
);

class _StatusApi implements EmergencyApi {
  String status = 'SEARCHING';
  int cancelCalls = 0;
  bool failFirstCancel = false;
  final cancelRequestIds = <String>[];

  @override
  Future<ApiResponse<Map<String, Object?>>> getEmergency(
    ApiRequest<Map<String, Object?>> request,
  ) async => ApiResponse(ok: true, data: {'status': status});

  @override
  Future<ApiResponse<Map<String, Object?>>> cancelEmergency(
    ApiRequest<Map<String, Object?>> request,
  ) async {
    cancelCalls++;
    cancelRequestIds.add(request.requestId);
    if (failFirstCancel && cancelCalls == 1) {
      return const ApiResponse(
        ok: false,
        error: ApiError(
          code: 'UNAVAILABLE',
          message: 'Unavailable',
          retryable: true,
        ),
      );
    }
    status = 'CANCELLED';
    return const ApiResponse(ok: true, data: {'status': 'CANCELLED'});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
