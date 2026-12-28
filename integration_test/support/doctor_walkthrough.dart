import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:safepulse/app/safepulse_app.dart';

Future<void> runDoctorWalkthrough(WidgetTester tester) async {
  await tester.pumpWidget(const SafePulseApp(firebaseConfigured: false));
  await tester.pumpAndSettle();

  final preview = find.text('Doctor app · local preview');
  await tester.ensureVisible(preview);
  await tester.tap(preview);
  await tester.pumpAndSettle();
  expect(find.text('Verification: VERIFIED'), findsOneWidget);

  await tester.tap(find.byType(Switch));
  await tester.pumpAndSettle();
  expect(find.text('Accept'), findsOneWidget);
  await tester.tap(find.text('Accept'));
  await tester.pumpAndSettle();
  expect(find.text('Status: ACCEPTED'), findsOneWidget);
  expect(find.text('Illustrative map'), findsOneWidget);

  for (final step in [
    ('Mark en route', 'Status: EN ROUTE'),
    ('Mark arrived', 'Status: ARRIVED'),
    ('Complete response', 'Nearby invitations'),
  ]) {
    final button = find.text(step.$1);
    await tester.scrollUntilVisible(
      button,
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text(step.$2), findsOneWidget);
  }
}
