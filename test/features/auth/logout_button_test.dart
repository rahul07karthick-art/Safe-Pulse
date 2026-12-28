import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:safepulse_contract/safepulse_contract.dart';

import 'package:safepulse/features/auth/auth_providers.dart';
import 'package:safepulse/features/auth/logout_button.dart';
import 'package:safepulse/features/patient/pending_emergency_request_store.dart';

void main() {
  testWidgets('clears pending SOS data before signing out', (tester) async {
    final events = <String>[];
    final auth = _FakeAuth(_FakeUser(), events);
    final store = _FakeStore(events);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          firebaseAuthProvider.overrideWithValue(auth),
          pendingEmergencyRequestStoreProvider.overrideWithValue(store),
        ],
        child: MaterialApp(
          home: Scaffold(appBar: AppBar(actions: [LogoutButton()])),
        ),
      ),
    );

    await tester.tap(find.byTooltip('Sign out'));
    await tester.pumpAndSettle();

    expect(events, ['clear:test-user', 'sign-out']);
  });
}

class _FakeAuth implements FirebaseAuth {
  _FakeAuth(this.currentUser, this.events);

  @override
  User? currentUser;

  final List<String> events;

  @override
  Future<void> signOut() async {
    events.add('sign-out');
    currentUser = null;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeUser implements User {
  @override
  String get uid => 'test-user';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeStore implements PendingEmergencyRequestStore {
  _FakeStore(this.events);

  final List<String> events;

  @override
  Future<void> clear(String uid) async {
    events.add('clear:$uid');
  }

  @override
  Future<ApiRequest<Map<String, Object?>>?> read(String uid) async => null;

  @override
  Future<void> write(
    String uid,
    ApiRequest<Map<String, Object?>> request,
  ) async {}
}
