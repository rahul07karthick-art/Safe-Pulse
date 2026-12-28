# Doctor module

The shared home screen opens a local simulation through **Doctor app · local preview**. Enable availability, accept the sample invitation, and advance through en route, arrived and completed. The floating preview control selects pending, verified or rejected screens. The illustrative map and navigation dialog use synthetic data. The simulation makes no Firebase calls.

## Shared app integration

The role router owned by Member 1 can construct a `DoctorController` with `FirebaseDoctorService` using the existing `emergencyApiProvider` and `DeviceDoctorLocation`. Pass it to `DoctorDashboard` with the current `DoctorVerification`, optional active emergency ID and sign-out callback. Keep one controller per doctor session and dispose it after the dashboard is removed. The dashboard stops foreground tracking when removed or when the app is paused. An active response can explicitly restart location sharing after returning.

The dashboard polls every 10 seconds and exposes `refresh()` for the notification integration to call when an invitation arrives. The shared API supplies invitation summaries, assigned case details and optional ETA. If a refresh fails, the previously displayed case details are cleared.

The application form accepts an optional `onProfileDraft` callback and initial profile. The current shared API has no application submission operation, and credential upload is not connected. Without a callback the form reports that submission is unavailable. Member 1 and Member 3 need to supply the onboarding integration before this is a complete application flow. Verification results must come from the shared account workflow.

## Maps and location

The Android manifest includes foreground location permissions. For an Android build with a configured Google Maps SDK, supply the `MAPS_API_KEY` Gradle property locally and run Flutter with `--dart-define=GOOGLE_MAPS_CONFIGURED=true`. Without that flag the view shows coordinates and a map configuration message. External navigation opens Google Maps directions when available. No background location mode is enabled.

## Checks

From the repository root run `flutter pub get`, `flutter analyze` and `flutter test test/features/doctor`. Dependency resolution updates the shared lockfile. Use the existing README's emulator setup for shared-app integration.

The local tests cover the simulated response lifecycle, an unavailable invitation, cancellation and the pending application form. Device testing is still needed for permission prompts, Maps rendering, external navigation and the shared emulator walkthrough.

## Local verification

Flutter 3.50.4 analysis passed with no issues. All seven doctor tests passed using
`flutter test --concurrency=1 test/features/doctor`. The Android debug build
also passed using `flutter build apk --debug --no-pub`. The output is
`build/app/outputs/flutter-apk/app-debug.apk`.

The APK opens the current shared home screen and its local doctor simulation.
It does not include a configured live Maps key or completed shared onboarding
integration. Device and emulator integration checks remain outstanding.

The Firestore and Functions emulators also started successfully in a local
startup smoke check using `tool/doctor_emulator_smoke.cjs`. This verifies
startup only. The live doctor workflow and physical-device behavior still
require separate integration testing.

The simulated device walkthrough is in
`integration_test/doctor_simulation_test.dart`. Its shared steps also run as a
widget test under `test/features/doctor/doctor_walkthrough_test.dart`. Run the
integration test on a connected Android device with
`flutter test integration_test/doctor_simulation_test.dart -d <device-id>`.
The device test uses synthetic data and does not exercise live Maps or Firebase.
