import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final firebaseAuthProvider = Provider<FirebaseAuth>(
  (ref) => FirebaseAuth.instance,
);

final authStateProvider = StreamProvider<User?>(
  (ref) => ref.watch(firebaseAuthProvider).authStateChanges(),
);

final serverAccountProvider = FutureProvider.family<ServerAccount?, String>((
  ref,
  uid,
) async {
  final firestore = FirebaseFirestore.instance;
  final userSnapshot = await firestore.collection('users').doc(uid).get();
  if (!userSnapshot.exists) return null;

  final roleValue = userSnapshot.data()?['role'];
  final role = roleValue is String ? roleValue : null;
  String? verificationStatus;
  if (role == 'doctor') {
    final doctorSnapshot = await firestore.collection('doctors').doc(uid).get();
    final statusValue = doctorSnapshot.data()?['verificationStatus'];
    verificationStatus = statusValue is String ? statusValue : null;
  }

  return ServerAccount(role: role, verificationStatus: verificationStatus);
});

class ServerAccount {
  const ServerAccount({required this.role, this.verificationStatus});

  final String? role;
  final String? verificationStatus;
}
