import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

const _notificationChannel = MethodChannel('safepulse/notifications');
const _emulatorMode = bool.fromEnvironment('USE_FIREBASE_EMULATORS');

String _requestId() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((value) => value.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

/// Shared logout entry point for any auth screen in the single app.
Future<void> signOutAndRemoveDeviceToken({
  FirebaseAuth? auth,
  FirebaseMessaging? messaging,
  FirebaseFunctions? functions,
}) async {
  final currentAuth = auth ?? FirebaseAuth.instance;
  final currentMessaging = messaging ?? FirebaseMessaging.instance;
  final currentFunctions = functions ?? FirebaseFunctions.instanceFor(region: 'us-central1');
  if (!_emulatorMode) {
    var didUnregister = false;
    try {
      final unregisteredFid = currentMessaging.onUnregistered.first;
      await currentMessaging.unregister();
      didUnregister = true;
      final fid = await unregisteredFid.timeout(const Duration(seconds: 15));
      if (currentAuth.currentUser != null) {
        await currentFunctions.httpsCallable('removeDeviceToken').call({
          'requestId': _requestId(),
          'data': {'fid': fid},
        });
      }
    } catch (_) {
      // Sign-out must remain possible if registration or backend cleanup fails.
    }
    if (!didUnregister) {
      try {
        await currentMessaging.unregister();
      } catch (_) {
        // Invalid installations are removed by the backend adapter on its next send.
      }
    }
  }
  await currentAuth.signOut();
}

class NotificationService {
  NotificationService({
    required this._navigatorKey,
    FirebaseAuth? auth,
    FirebaseFirestore? firestore,
    FirebaseFunctions? functions,
    FirebaseMessaging? messaging,
  }) : _auth = auth ?? FirebaseAuth.instance,
       _firestore = firestore ?? FirebaseFirestore.instance,
       _functions = functions ?? FirebaseFunctions.instanceFor(region: 'us-central1'),
       _messaging = messaging ?? FirebaseMessaging.instance;

  final GlobalKey<NavigatorState> _navigatorKey;
  final FirebaseAuth _auth;
  final FirebaseFirestore _firestore;
  final FirebaseFunctions _functions;
  final FirebaseMessaging _messaging;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  final Set<String> _handledNotificationIds = <String>{};
  ({String role, String emergencyId, String status, bool isInvitation, String expectedUid})? _pendingDestination;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _profileSubscription;
  bool _started = false;

  Future<void> start() async {
    if (_started) return;
    _started = true;
    _notificationChannel.setMethodCallHandler((call) async {
      if (call.method == 'notificationTap' && call.arguments is Map) {
        await _handleTap(Map<String, Object?>.from(call.arguments as Map));
      }
    });
    _subscriptions.add(FirebaseMessaging.onMessage.listen(_showForegroundNotification));
    _subscriptions.add(FirebaseMessaging.onMessageOpenedApp.listen(_handleRemoteTap));
    if (!_emulatorMode) {
      _subscriptions.add(_messaging.onRegistered.listen(_registerInstallation));
      _subscriptions.add(_messaging.onUnregistered.listen(_removeInstallation));
      _subscriptions.add(_auth.authStateChanges().listen((user) async {
        await _profileSubscription?.cancel();
        _profileSubscription = null;
        if (user == null) return;
        _profileSubscription = _firestore.collection('users').doc(user.uid).snapshots().listen((profile) {
          if ({'patient', 'doctor', 'admin'}.contains(profile.data()?['role'])) {
            unawaited(_enableForUser(user));
          }
        });
      }));
    }

    final initial = await _messaging.getInitialMessage();
    if (initial != null) await _handleRemoteTap(initial);
    try {
      final nativeInitial = await _notificationChannel.invokeMapMethod<String, Object?>(
        'getInitialNotification',
      );
      if (nativeInitial != null) await _handleTap(nativeInitial);
    } on PlatformException {
      // The app still supports FCM taps when the native bridge is unavailable.
    }
  }

  /// Produces a local Android notification only in the isolated emulator demo.
  /// Its tap still goes through the same live Auth and backend rechecks.
  Future<void> simulateNotification({
    required String type,
    required String emergencyId,
    String? status,
  }) async {
    if (!_emulatorMode) return;
    final data = <String, Object?>{
      'type': type,
      'emergencyId': emergencyId,
      'status': status,
      'notificationId': 'demo-$type-$emergencyId-${status ?? 'invitation'}',
    };
    final copy = _safeCopy(data);
    if (copy == null) return;
    await _notificationChannel.invokeMethod<void>('showNotification', {
      ...data,
      'title': copy.$1,
      'body': copy.$2,
    });
  }

  Future<void> dispose() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    _subscriptions.clear();
    await _profileSubscription?.cancel();
    _profileSubscription = null;
  }

  /// Call before FirebaseAuth.signOut so the callable still has the account
  /// identity needed to remove this device's token.
  Future<void> unregisterBeforeSignOut() async {
    if (_emulatorMode) return;
    try {
      final unregisteredFid = _messaging.onUnregistered.first;
      await _messaging.unregister();
      final fid = await unregisteredFid.timeout(const Duration(seconds: 15));
      if (_auth.currentUser == null) return;
      await _functions.httpsCallable('removeDeviceToken').call({
        'requestId': _requestId(),
        'data': {'fid': fid},
      });
    } catch (_) {
      // Sign-out must remain possible when the network is unavailable.
    }
  }

  Future<void> signOut() async {
    await signOutAndRemoveDeviceToken(auth: _auth, messaging: _messaging, functions: _functions);
  }

  Future<void> _enableForUser(User user) async {
    if (_emulatorMode || _auth.currentUser?.uid != user.uid) {
      return;
    }
    try {
      final profile = await _firestore.collection('users').doc(user.uid).get();
      if (_auth.currentUser?.uid != user.uid ||
          !{'patient', 'doctor', 'admin'}.contains(profile.data()?['role'])) {
        return;
      }
      final settings = await _messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      if (settings.authorizationStatus == AuthorizationStatus.denied) return;
      await _messaging.setAutoInitEnabled(true);
      final registeredFid = _messaging.onRegistered.first;
      await _messaging.register();
      final fid = await registeredFid.timeout(const Duration(seconds: 15));
      if (_auth.currentUser?.uid == user.uid) {
        await _registerInstallation(fid);
      }
    } on FirebaseFunctionsException {
      // Token registration is best-effort; the backend state remains usable.
    } on FirebaseException {
      // A disconnected Firebase project should not block app use.
    } on TimeoutException {
      // A delayed registration callback is retried on the next authenticated start.
    }
  }

  Future<void> _registerInstallation(String fid) async {
    if (_emulatorMode || _auth.currentUser == null) return;
    try {
      await _functions.httpsCallable('registerDeviceToken').call({
        'requestId': _requestId(),
        'data': {'fid': fid, 'platform': 'android'},
      });
    } on FirebaseFunctionsException {
      // Retried on the next installation refresh or authenticated app start.
    }
  }

  Future<void> _removeInstallation(String fid) async {
    if (_emulatorMode || _auth.currentUser == null) return;
    try {
      await _functions.httpsCallable('removeDeviceToken').call({
        'requestId': _requestId(),
        'data': {'fid': fid},
      });
    } on FirebaseFunctionsException {
      // Explicit sign-out also attempts server cleanup before unregistering.
    }
  }

  Future<void> _showForegroundNotification(RemoteMessage message) async {
    final data = Map<String, Object?>.from(message.data);
    final copy = _safeCopy(data);
    if (copy == null) return;
    final id = data['notificationId']?.toString() ?? '';
    if (id.isNotEmpty && !_remember(id)) return;
    try {
      await _notificationChannel.invokeMethod<void>('showNotification', {
        'notificationId': id,
        'emergencyId': data['emergencyId'],
        'type': data['type'],
        'status': data['status'],
        'title': copy.$1,
        'body': copy.$2,
      });
    } on PlatformException {
      // Notification display is best-effort on devices without the bridge.
    }
  }

  Future<void> _handleRemoteTap(RemoteMessage message) =>
      _handleTap(Map<String, Object?>.from(message.data));

  Future<void> _handleTap(Map<String, Object?> data) async {
    final emergencyId = data['emergencyId']?.toString() ?? '';
    final notificationId = data['notificationId']?.toString() ?? '';
    final type = data['type']?.toString() ?? '';
    if (!RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(emergencyId) ||
        !{'invitation', 'patient_update'}.contains(type)) {
      return;
    }
    if (notificationId.isNotEmpty && !_remember(notificationId)) return;
    final user = _auth.currentUser;
    if (user == null) return;
    try {
      await user.reload();
      final currentUser = _auth.currentUser;
      if (currentUser == null) return;
      await currentUser.getIdToken(true);
      final profile = await _firestore.collection('users').doc(currentUser.uid).get();
      final role = profile.data()?['role'];
      if (role == 'patient' && type == 'patient_update') {
        final emergency = await _readEmergency('getEmergency', emergencyId);
        if (emergency == null || emergency['patientId'] != currentUser.uid) return;
        _openDestination(role: 'patient', emergencyId: emergencyId, status: emergency['status']?.toString() ?? '', expectedUid: currentUser.uid);
        return;
      }
      if (role != 'doctor' || type != 'invitation') return;
      final doctor = await _firestore.collection('doctors').doc(currentUser.uid).get();
      if (doctor.data()?['verificationStatus'] != 'VERIFIED') return;
      final invitations = await _readEmergency('listEmergencyInvitations');
      final matchingInvitations = (invitations?['invitations'] as List<Object?>? ?? const [])
          .whereType<Map>()
          .map((entry) => Map<String, Object?>.from(entry))
          .where((entry) => entry['emergencyId'] == emergencyId)
          .toList(growable: false);
      final currentInvitation = matchingInvitations.isEmpty ? null : matchingInvitations.first;
      if (currentInvitation != null) {
        _openDestination(role: 'doctor', emergencyId: emergencyId, status: 'SEARCHING', isInvitation: true, expectedUid: currentUser.uid);
        return;
      }
      // The push may have arrived after another doctor accepted it. Only the
      // assigned, verified doctor may still open the active assignment.
      final emergency = await _readEmergency('getEmergency', emergencyId);
      if (emergency?['assignedDoctorId'] == currentUser.uid &&
          {'ACCEPTED', 'EN_ROUTE', 'ARRIVED'}.contains(emergency?['status'])) {
        _openDestination(role: 'doctor', emergencyId: emergencyId, status: emergency?['status']?.toString() ?? '', expectedUid: currentUser.uid);
      }
    } on FirebaseAuthException {
      // A stale login never receives a notification route.
    } on FirebaseFunctionsException {
      // Permission, assignment, and invitation state are always rechecked online.
    } on FirebaseException {
      // Offline taps are discarded; opening the app normally remains available.
    }
  }

  Future<Map<String, Object?>?> _readEmergency(String operation, [String? emergencyId]) async {
    final data = emergencyId == null ? <String, Object?>{} : {'emergencyId': emergencyId};
    final response = await _functions.httpsCallable(operation).call<Object?>({
      'requestId': _requestId(),
      'data': data,
    });
    final envelope = response.data;
    if (envelope is! Map || envelope['ok'] != true || envelope['data'] is! Map) return null;
    return Map<String, Object?>.from(envelope['data'] as Map);
  }

  void _openDestination({required String role, required String emergencyId, required String status, required String expectedUid, bool isInvitation = false}) {
    final navigator = _navigatorKey.currentState;
    if (navigator == null) {
      _pendingDestination = (role: role, emergencyId: emergencyId, status: status, isInvitation: isInvitation, expectedUid: expectedUid);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final pending = _pendingDestination;
        if (pending == null) return;
        _pendingDestination = null;
        if (_auth.currentUser?.uid != pending.expectedUid) return;
        _openDestination(
          role: pending.role,
          emergencyId: pending.emergencyId,
          status: pending.status,
          isInvitation: pending.isInvitation,
          expectedUid: pending.expectedUid,
        );
      });
      return;
    }
    navigator.push(MaterialPageRoute<void>(
      builder: (_) => NotificationDestinationScreen(
        role: role,
        emergencyId: emergencyId,
        status: status,
        isInvitation: isInvitation,
        functions: _functions,
      ),
    ));
  }

  bool _remember(String id) {
    if (_handledNotificationIds.contains(id)) return false;
    _handledNotificationIds.add(id);
    if (_handledNotificationIds.length > 100) _handledNotificationIds.remove(_handledNotificationIds.first);
    return true;
  }

  (String, String)? _safeCopy(Map<String, Object?> data) {
    if (data['type'] == 'invitation') return ('SafePulse', 'A new request needs review.');
    if (data['type'] != 'patient_update') return null;
    return switch (data['status']) {
      'ACCEPTED' => ('SafePulse update', 'A responder accepted the request.'),
      'EN_ROUTE' => ('SafePulse update', 'The responder is travelling.'),
      'ARRIVED' => ('SafePulse update', 'The responder has arrived.'),
      'COMPLETED' => ('SafePulse update', 'The request is complete.'),
      _ => null,
    };
  }
}

class NotificationDestinationScreen extends StatefulWidget {
  const NotificationDestinationScreen({
    required this.role,
    required this.emergencyId,
    required this.status,
    required this.isInvitation,
    required this.functions,
    super.key,
  });

  final String role;
  final String emergencyId;
  final String status;
  final bool isInvitation;
  final FirebaseFunctions functions;

  @override
  State<NotificationDestinationScreen> createState() => _NotificationDestinationScreenState();
}

class _NotificationDestinationScreenState extends State<NotificationDestinationScreen> {
  bool _working = false;
  String? _message;

  Future<void> _accept() async {
    setState(() { _working = true; _message = null; });
    try {
      await widget.functions.httpsCallable('acceptEmergency').call({
        'requestId': _requestId(),
        'data': {'emergencyId': widget.emergencyId},
      });
      if (mounted) setState(() { _message = 'Request accepted. Refreshing status…'; });
    } on FirebaseFunctionsException catch (error) {
      if (mounted) setState(() { _message = error.message ?? 'This invitation is no longer available.'; });
    } finally {
      if (mounted) setState(() { _working = false; });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.role == 'doctor' ? 'Doctor dashboard' : 'Patient dashboard')),
    body: SafeArea(child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(widget.isInvitation ? 'New request' : 'Emergency status', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 12),
        Text('Status: ${widget.status}'),
        const SizedBox(height: 8),
        Text('Reference: ${widget.emergencyId}'),
        const SizedBox(height: 24),
        if (widget.isInvitation) FilledButton(
          onPressed: _working ? null : _accept,
          child: Text(_working ? 'Working…' : 'Accept request'),
        ),
        if (_message != null) Text(_message!),
        const SizedBox(height: 12),
        const Text('This view opens only after the signed-in account and current assignment are checked.'),
      ]),
    )),
  );
}
