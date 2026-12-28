import 'package:flutter_test/flutter_test.dart';
import 'package:safepulse/features/doctor/doctor_controller.dart';
import 'package:safepulse/features/doctor/doctor_demo.dart';
import 'package:safepulse/features/doctor/doctor_models.dart';
import 'package:safepulse/features/doctor/doctor_services.dart';

class ExpiredInvitationService extends DemoDoctorService {
  @override
  Future<void> accept(String id) async {
    throw const DoctorFailure('Invitation is no longer available.');
  }
}

class CancelledCaseService extends DemoDoctorService {
  @override
  Future<DoctorCase> emergency(String id) async =>
      DoctorCase(id: id, status: 'CANCELLED');
}

class DeniedLocation extends DemoDoctorLocation {
  @override
  Future<void> requestPermission() async {
    throw const DoctorFailure('Location permission is required.');
  }
}

void main() {
  test('denied location leaves availability disabled', () async {
    final controller = DoctorController(
      service: DemoDoctorService(),
      location: DeniedLocation(),
    );
    await controller.setAvailable(true);
    expect(controller.available, isFalse);
    expect(controller.sharingLocation, isFalse);
    expect(controller.error, contains('permission'));
    await controller.endSession();
    controller.dispose();
  });

  test('accept and advance a simulated response', () async {
    final controller = DoctorController(
      service: DemoDoctorService(),
      location: DemoDoctorLocation(),
    );
    await controller.setAvailable(true);
    expect(controller.invitations, hasLength(1));
    await controller.accept(controller.invitations.single.id);
    expect(controller.active?.status, 'ACCEPTED');
    expect(controller.active?.location, isNotNull);
    await controller.advance('EN_ROUTE');
    expect(controller.active?.status, 'EN_ROUTE');
    await controller.advance('ARRIVED');
    await controller.advance('COMPLETED');
    expect(controller.active, isNull);
    expect(controller.sharingLocation, isFalse);
    await controller.endSession();
    controller.dispose();
  });

  test(
    'failed acceptance reports the error and leaves no active case',
    () async {
      final controller = DoctorController(
        service: ExpiredInvitationService(),
        location: DemoDoctorLocation(),
      );
      await controller.setAvailable(true);
      await controller.accept(controller.invitations.single.id);
      expect(controller.activeId, isNull);
      expect(controller.error, contains('no longer available'));
      await controller.endSession();
      controller.dispose();
    },
  );

  test('cancelled response clears displayed case and stops tracking', () async {
    final controller = DoctorController(
      service: CancelledCaseService(),
      location: DemoDoctorLocation(),
    );
    await controller.setAvailable(true);
    await controller.accept(controller.invitations.single.id);
    expect(controller.activeId, isNull);
    expect(controller.active, isNull);
    expect(controller.sharingLocation, isFalse);
    await controller.endSession();
    controller.dispose();
  });
}
