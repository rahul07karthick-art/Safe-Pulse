import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:safepulse_contract/safepulse_contract.dart';
import 'package:uuid/uuid.dart';

import '../../core/api/firebase_emergency_api.dart';
import '../auth/auth_providers.dart';
import '../auth/logout_button.dart';
import 'active_emergency_status_screen.dart';
import 'emergency_call_button.dart';
import 'pending_emergency_request_store.dart';

abstract interface class PatientLocationService {
  Future<Position> getCurrentPosition();
}

class DevicePatientLocationService implements PatientLocationService {
  @override
  Future<Position> getCurrentPosition() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw const LocationServiceDisabledException();
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever ||
        permission == LocationPermission.unableToDetermine) {
      throw const PermissionDeniedException('Location permission unavailable');
    }
    return Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: Duration(seconds: 20),
      ),
    );
  }
}

final patientLocationServiceProvider = Provider<PatientLocationService>(
  (ref) => DevicePatientLocationService(),
);

class PatientHomeScreen extends ConsumerStatefulWidget {
  const PatientHomeScreen({super.key});

  @override
  ConsumerState<PatientHomeScreen> createState() => _PatientHomeScreenState();
}

class _PatientHomeScreenState extends ConsumerState<PatientHomeScreen> {
  ApiRequest<Map<String, Object?>>? _pendingRequest;
  bool _storageReady = false;
  bool _busy = false;
  String? _message;
  bool _messageIsError = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(_restorePendingRequest);
  }

  String? get _uid => ref.read(firebaseAuthProvider).currentUser?.uid;

  Future<void> _restorePendingRequest() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _storageReady = false;
      _message = null;
    });
    try {
      final uid = _uid;
      if (uid == null) throw StateError('Patient session is unavailable.');
      final pending = await ref
          .read(pendingEmergencyRequestStoreProvider)
          .read(uid);
      if (!mounted) return;
      setState(() {
        _pendingRequest = pending;
        _storageReady = true;
        _message = pending == null
            ? null
            : 'A previous SOS result was not confirmed. Retry the same SOS to safely check its result.';
        _messageIsError = pending != null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _storageReady = false;
        _message = 'We could not check saved SOS data securely. Retry this check before starting another SOS.';
        _messageIsError = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _activate() async {
    if (_busy || !_storageReady) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      var request = _pendingRequest;
      request ??= await _newRequest();
      if (request == null) return;
      final uid = _uid;
      if (uid == null) {
        _showLocationFailure('Your sign-in session ended. Sign in again before sending SOS.');
        return;
      }
      if (_pendingRequest == null) {
        try {
          await ref
              .read(pendingEmergencyRequestStoreProvider)
              .write(uid, request);
          _pendingRequest = request;
        } catch (_) {
          if (mounted) {
            setState(() {
              _message = 'We could not save this SOS securely, so it was not sent. Check device storage and try again.';
              _messageIsError = true;
            });
          }
          return;
        }
      }
      final response = await ref.read(emergencyApiProvider).createEmergency(request);
      if (!mounted) return;
      if (!response.ok) {
        final retryable = response.error?.retryable == true ||
            const {'UNAVAILABLE', 'DEADLINE_EXCEEDED', 'INTERNAL', 'UNKNOWN', 'ABORTED'}
                .contains(response.error?.code);
        if (!retryable) await _clearPendingRequest(uid);
        setState(() {
          _message = retryable
              ? 'We could not confirm the result. Retry to check this same SOS.'
              : (response.error?.message ?? 'SOS could not be created. Try again.');
          _messageIsError = true;
        });
        return;
      }
      final data = response.data ?? const <String, Object?>{};
      final id = data['emergencyId'];
      final status = data['status'];
      if (id is! String ||
          id.isEmpty ||
          status is! String ||
          status != EmergencyStatus.searching.wireValue) {
        setState(() {
          _message = 'The service response could not be confirmed. Retry this same SOS.';
          _messageIsError = true;
        });
        return;
      }
      await _clearPendingRequest(uid);
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => ActiveEmergencyStatusScreen(emergencyId: id, status: status),
      ));
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _message = 'We could not confirm the SOS result. Retry to safely check the same request.';
        _messageIsError = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clearPendingRequest(String uid) async {
    try {
      await ref.read(pendingEmergencyRequestStoreProvider).clear(uid);
      _pendingRequest = null;
    } catch (_) {
      // Keep the request available for an idempotent replay if secure deletion
      // fails. The backend returns the original emergency for this same ID.
    }
  }

  Future<ApiRequest<Map<String, Object?>>?> _newRequest() async {
    try {
      final position = await ref.read(patientLocationServiceProvider).getCurrentPosition();
      return ApiRequest(
        requestId: const Uuid().v4(),
        data: {
          'category': EmergencyCategory.other.wireValue,
          'location': GeoPointInput(
            latitude: position.latitude,
            longitude: position.longitude,
            accuracyM: position.accuracy,
          ).toJson(),
        },
      );
    } on LocationServiceDisabledException {
      _showLocationFailure('Turn on location services, then try SOS again.');
    } on PermissionDeniedException {
      _showLocationFailure('Location permission is needed to send your position to responders. Allow it in app settings, or call official emergency services now.');
    } on TimeoutException {
      _showLocationFailure('GPS did not respond in time. Move to an open area and try SOS again, or call official emergency services now.');
    } catch (_) {
      _showLocationFailure('We could not get your location. Check GPS and try again, or call official emergency services now.');
    }
    return null;
  }

  void _showLocationFailure(String message) {
    if (!mounted) return;
    setState(() {
      _message = message;
      _messageIsError = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('SafePulse'), actions: const [LogoutButton()]),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 24),
                  Text('Need emergency help?', style: Theme.of(context).textTheme.headlineSmall, textAlign: TextAlign.center),
                  const SizedBox(height: 8),
                  Text('Tap SOS to share your current location and request a responder.', textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyLarge),
                  const SizedBox(height: 28),
                  Semantics(
                    button: true,
                    label: _busy ? 'Sending SOS' : 'Send SOS and request emergency help',
                    child: SizedBox(
                      width: 232,
                      height: 232,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: colors.error,
                          foregroundColor: colors.onError,
                          shape: const CircleBorder(),
                        ),
                        onPressed: _busy || !_storageReady ? null : _activate,
                        child: _busy
                            ? const CircularProgressIndicator(color: Colors.white)
                            : const Text('SOS', style: TextStyle(fontSize: 48, fontWeight: FontWeight.w800)),
                      ),
                    ),
                  ),
                  if (_message != null) ...[
                    const SizedBox(height: 20),
                    Semantics(liveRegion: true, child: Text(_message!, textAlign: TextAlign.center, style: TextStyle(color: _messageIsError ? colors.error : colors.primary))),
                    if (!_storageReady) ...[
                      const SizedBox(height: 8),
                      FilledButton.tonal(
                        onPressed: _busy ? null : _restorePendingRequest,
                        child: const Text('Retry secure check'),
                      ),
                    ] else if (_pendingRequest != null) ...[
                      const SizedBox(height: 8),
                      FilledButton.tonal(
                        onPressed: _busy ? null : _activate,
                        child: const Text('Retry same SOS'),
                      ),
                    ],
                  ],
                  const SizedBox(height: 24),
                  Card(
                    color: colors.errorContainer,
                    child: const Padding(
                      padding: EdgeInsets.all(16),
                      child: Row(children: [Icon(Icons.phone_in_talk_outlined), SizedBox(width: 12), Expanded(child: Text('For immediate danger, call your local official emergency number. SafePulse does not replace emergency services.'))]),
                    ),
                  ),
                  const SizedBox(height: 8),
                  const EmergencyCallButton(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
