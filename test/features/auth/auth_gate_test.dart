import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:safepulse_contract/safepulse_contract.dart';

import 'package:safepulse/features/auth/auth_gate.dart';
import 'package:safepulse/features/auth/auth_providers.dart';
import 'package:safepulse/features/patient/pending_emergency_request_store.dart';

void main() {
  testWidgets('routes a server-assigned patient to the SOS home', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        user: _FakeUser(),
        account: const ServerAccount(role: 'patient'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Need emergency help?'), findsOneWidget);
    expect(find.text('SOS'), findsOneWidget);
  });

  testWidgets('keeps an unverified doctor out of the responder dashboard', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        user: _FakeUser(),
        account: const ServerAccount(
          role: 'doctor',
          verificationStatus: 'PENDING',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Doctor verification pending'), findsOneWidget);
    expect(find.text('Doctor access verified'), findsNothing);
  });

  testWidgets('blocks an account with no server-assigned role', (tester) async {
    await tester.pumpWidget(_app(user: _FakeUser(), account: null));
    await tester.pumpAndSettle();

    expect(find.text('Account access is pending'), findsOneWidget);
    expect(find.text('Create your account'), findsNothing);
  });

  testWidgets('does not clear pending SOS data on an auth stream error', (
    tester,
  ) async {
    final controller = StreamController<User?>();
    addTearDown(controller.close);
    final store = _NoopStore();
    await tester.pumpWidget(_streamApp(controller, store));

    controller.add(_FakeUser());
    await tester.pumpAndSettle();
    expect(find.text('Need emergency help?'), findsOneWidget);

    controller.addError(StateError('temporary auth stream failure'));
    await tester.pumpAndSettle();
    expect(find.text('Sign-in status unavailable'), findsOneWidget);
    expect(store.clearedUids, isEmpty);
  });
}

Widget _app({required User? user, required ServerAccount? account}) =>
    ProviderScope(
      overrides: [
        firebaseAuthProvider.overrideWithValue(_FakeAuth(user)),
        authStateProvider.overrideWith((ref) => Stream.value(user)),
        serverAccountProvider(user?.uid ?? 'unused')
            .overrideWith((ref) async => account),
        pendingEmergencyRequestStoreProvider.overrideWithValue(_NoopStore()),
      ],
      child: const MaterialApp(home: AuthGate()),
    );

Widget _streamApp(StreamController<User?> controller, _NoopStore store) =>
    ProviderScope(
      overrides: [
        firebaseAuthProvider.overrideWithValue(_FakeAuth(_FakeUser())),
        authStateProvider.overrideWith((ref) => controller.stream),
        serverAccountProvider('test-user')
            .overrideWith((ref) async => const ServerAccount(role: 'patient')),
        pendingEmergencyRequestStoreProvider.overrideWithValue(store),
      ],
      child: const MaterialApp(home: AuthGate()),
    );

class _FakeAuth implements FirebaseAuth {
  _FakeAuth(this.currentUser);

  @override
  final User? currentUser;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeUser implements User {
  @override
  String get uid => 'test-user';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoopStore implements PendingEmergencyRequestStore {
  final clearedUids = <String>[];

  @override
  Future<void> clear(String uid) async {
    clearedUids.add(uid);
  }

  @override
  Future<ApiRequest<Map<String, Object?>>?> read(String uid) async => null;

  @override
  Future<void> write(
    String uid,
    ApiRequest<Map<String, Object?>> request,
  ) async {}
}
