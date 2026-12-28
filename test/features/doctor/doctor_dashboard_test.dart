import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safepulse/features/doctor/doctor_controller.dart';
import 'package:safepulse/features/doctor/doctor_dashboard.dart';
import 'package:safepulse/features/doctor/doctor_demo.dart';
import 'package:safepulse/features/doctor/doctor_models.dart';
import 'package:safepulse/features/navigation/doctor_navigation.dart';
import 'package:safepulse_contract/safepulse_contract.dart';

void main() {
  testWidgets('simulated navigation shows an illustrative route', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: DoctorNavigationView(
              preview: true,
              emergency: DoctorCase(
                id: 'demo',
                status: 'ACCEPTED',
                location: GeoPointInput(latitude: 12.97, longitude: 77.59),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Illustrative map'), findsOneWidget);
    await tester.tap(find.text('Open turn-by-turn navigation'));
    await tester.pumpAndSettle();
    expect(find.text('Simulated navigation'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Simulated navigation'), findsNothing);
  });

  testWidgets('pending application shows details form', (tester) async {
    final controller = DoctorController(
      service: DemoDoctorService(),
      location: DemoDoctorLocation(),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: DoctorDashboard(
          controller: controller,
          verification: DoctorVerification.pending,
        ),
      ),
    );
    expect(find.text('Verification: PENDING'), findsOneWidget);
    expect(find.text('Available for invitations'), findsNothing);
    await tester.tap(find.text('Doctor application details'));
    await tester.pumpAndSettle();
    expect(find.text('Registration number'), findsOneWidget);
    await tester.tap(find.text('Save application details'));
    await tester.pump();
    expect(find.text('Required'), findsNWidgets(4));
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });
}
