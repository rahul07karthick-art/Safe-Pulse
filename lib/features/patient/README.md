# Patient module

`PatientHomeScreen` is the shared app's patient landing screen. It requests device location only after SOS activation, creates an `OTHER` request through `EmergencyApi`, and opens status only after a successful backend response. Before calling the backend, the exact request ID and payload are saved to platform secure storage under the signed-in UID. On restart, the app restores that request and retries with the same ID and payload. A storage read or write failure blocks SOS submission so an uncertain request cannot be lost. Confirmed success clears the record; sign-out clears the user's record. The home screen has one prominent SOS action and an always available device-dialer shortcut for official emergency services.

`PatientLocationService` and `emergencyApiProvider` are injectable seams for emulator and widget tests. Use fake coordinates only. The API contract currently requires a valid location for `createEmergency`; if permission is denied, GPS is unavailable, or the fix times out, the client explains why it could not send SOS. Supporting a location-less SOS requires a coordinated backend contract change.

The status screen reads fresh state with `getEmergency` on entry and when the user taps Refresh, requests ETA only while status is `ACCEPTED` or `EN_ROUTE`, shows responder coordinates only when returned by the authorized backend view, and confirms cancellation before calling `cancelEmergency`. Uncertain cancellation retries reuse the same request ID during the active screen session. Status is not automatically polled; refresh manually when a new update is expected.

`EmergencyCallButton` opens the device dialer and never initiates a call. Its default is India emergency number `112`; configure another region with `--dart-define=SAFE_PULSE_EMERGENCY_NUMBER=...`.

## Emulator setup

Follow the root README's `tool/firebase.local.json` setup and run `flutter run --dart-define-from-file=tool/firebase.local.json`. Register a fake email/password account in the app, then seed an emulator-only `users/{uid}` record with `role: patient` in Firestore using that Auth user's UID. Registration intentionally does not create or assign the role. For a doctor test account, only the emulator fixture/admin workflow should set `role: doctor`; access stays blocked until its server-managed `verificationStatus` is `VERIFIED`.

Use Android emulator location simulation and fake accounts only. The widget tests inject `PatientLocationService`, `EmergencyApi`, secure request storage, and Firebase Auth; they use the fixed test coordinate `12.9716, 77.5946`. Run them with `flutter test test/features/patient`. Run `flutter analyze` from the repository root for static checks.
