import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:safepulse_contract/safepulse_contract.dart';

import 'doctor_models.dart';
import 'doctor_services.dart';

class DoctorController extends ChangeNotifier {
  DoctorController({required this.service, required this.location});
  final DoctorService service;
  final DoctorLocationService location;

  bool available = false;
  bool busy = false;
  String? error;
  String? activeId;
  DoctorCase? active;
  List<DoctorInvitation> invitations = const [];
  Timer? _poll;
  StreamSubscription<GeoPointInput>? _positions;
  DateTime? _lastPublished;
  bool _publishing = false;
  bool _closed = false;
  int _epoch = 0;
  bool get sharingLocation => _positions != null;

  void start({String? activeEmergencyId}) {
    activeId = activeEmergencyId;
    _poll ??= Timer.periodic(const Duration(seconds: 10), (_) => refresh());
    refresh();
  }

  void _notify() {
    if (!_closed) notifyListeners();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (busy || _closed) return;
    busy = true;
    error = null;
    _notify();
    try {
      await action();
    } on DoctorFailure catch (e) {
      error = e.message;
    } catch (_) {
      error = 'Connection or location unavailable. Please try again.';
    } finally {
      busy = false;
      _notify();
    }
  }

  Future<void> refresh() => _run(_refresh);

  Future<void> _refresh() async {
    final epoch = _epoch;
    if (activeId case final id?) {
      try {
        final fresh = await service.emergency(id);
        if (epoch != _epoch) return;
        active = fresh;
        if (fresh.isTerminal) {
          active = null;
          activeId = null;
          available = false;
          await _stopPositions();
          await _markUnavailable();
        }
      } catch (_) {
        if (epoch != _epoch) return;
        active = null;
        await _stopPositions();
        rethrow;
      }
    } else if (available) {
      try {
        final fresh = await service.invitations();
        if (epoch != _epoch) return;
        invitations = fresh
            .where((i) => i.expiresAt.isAfter(DateTime.now()))
            .toList();
      } catch (_) {
        if (epoch != _epoch) return;
        invitations = const [];
        rethrow;
      }
    }
  }

  Future<void> setAvailable(bool value) => _run(() async {
    if (activeId != null) return;
    if (value) {
      final epoch = _epoch;
      await location.requestPermission();
      final point = await location.current();
      if (epoch != _epoch) return;
      await service.publishLocation(point);
      if (epoch != _epoch) return;
      await service.availability(true);
      if (epoch != _epoch) {
        await service.availability(false);
        return;
      }
      available = true;
      _lastPublished = DateTime.now();
      _watch();
      await _refresh();
    } else {
      await _stopPositions();
      available = false;
      invitations = const [];
      await service.availability(false);
    }
  });

  void _watch() {
    _positions?.cancel();
    _positions = location.watch().listen(
      (point) async {
        final now = DateTime.now();
        if (_closed ||
            _publishing ||
            (!available && activeId == null) ||
            (_lastPublished != null &&
                now.difference(_lastPublished!).inSeconds < 15)) {
          return;
        }
        _publishing = true;
        try {
          await service.publishLocation(point);
          _lastPublished = now;
        } catch (_) {
          error =
              'Location update failed. Check your connection and permissions.';
          _notify();
        } finally {
          _publishing = false;
        }
      },
      onError: (Object _) {
        error = 'Location updates stopped. Check device location permissions.';
        available = false;
        invitations = const [];
        _positions?.cancel();
        _positions = null;
        unawaited(_markUnavailable());
        _notify();
      },
    );
  }

  Future<void> accept(String id) => _run(() async {
    final epoch = _epoch;
    await service.accept(id);
    if (epoch != _epoch) return;
    activeId = id;
    invitations = const [];
    await _refresh();
  });

  Future<void> decline(String id) => _run(() async {
    await service.decline(id);
    await _refresh();
  });

  Future<void> advance(String status) => _run(() async {
    final epoch = _epoch;
    final id = activeId;
    if (id == null) return;
    await service.advance(id, status);
    if (epoch != _epoch) return;
    if (status == 'COMPLETED') {
      active = null;
      activeId = null;
      available = false;
      invitations = const [];
      await _stopPositions();
      await _markUnavailable();
    } else {
      await _refresh();
    }
  });

  Future<void> resumeSharing() => _run(() async {
    final epoch = _epoch;
    if (activeId == null) return;
    await location.requestPermission();
    final point = await location.current();
    if (epoch != _epoch) return;
    await service.publishLocation(point);
    if (epoch != _epoch) return;
    _lastPublished = DateTime.now();
    _watch();
  });

  /// Stop foreground tracking when the app leaves the foreground.
  Future<void> suspend() async {
    _epoch++;
    _poll?.cancel();
    _poll = null;
    final wasAvailable = available;
    available = false;
    active = null;
    invitations = const [];
    await _stopPositions();
    if (wasAvailable) {
      try {
        await service.availability(false).timeout(const Duration(seconds: 5));
      } catch (_) {}
    }
    _notify();
  }

  Future<void> _stopPositions() async {
    final subscription = _positions;
    _positions = null;
    await subscription?.cancel();
  }

  Future<void> _markUnavailable() async {
    try {
      await service.availability(false).timeout(const Duration(seconds: 5));
    } catch (_) {}
  }

  /// Call before leaving the doctor session, including on sign-out.
  Future<void> endSession() async {
    _epoch++;
    _poll?.cancel();
    _poll = null;
    final wasAvailable = available;
    available = false;
    active = null;
    activeId = null;
    invitations = const [];
    await _stopPositions();
    if (wasAvailable) {
      try {
        await service.availability(false).timeout(const Duration(seconds: 5));
      } catch (_) {
        // The server may still show availability until the next session.
      }
    }
    _notify();
  }

  @override
  void dispose() {
    _closed = true;
    _epoch++;
    _poll?.cancel();
    _positions?.cancel();
    super.dispose();
  }
}
