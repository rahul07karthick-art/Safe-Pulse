# Member 4 notifications and demo checklist

Member 4's work is part of the existing Flutter app and Firebase Functions project. There is no second app.

## Safety defaults

- The Functions emulator selects `SimulatedNotificationAdapter`; it logs only an event kind, a shortened recipient hash, the opaque emergency ID, and (for patient updates) the lifecycle status. It never contacts FCM.
- FCM is disabled in a deployed Functions environment unless `NOTIFICATION_ADAPTER=fcm` is explicitly configured.
- FCM copy and data never include a patient name, precise location, category, distance, free text, or medical details. The Android channel is named `SafePulse updates` and uses generic lock-screen text.
- Token registration and removal use authenticated callables. Firestore rules deny clients access to token records and the ownership index.
- The backend uses the server-owned account role; doctor invitation routing also checks verification and the live invitation/assignment callables. App Check enforcement follows the existing `ENFORCE_APP_CHECK=true` release setting.
- The 112 and 108 shortcuts use Android `ACTION_DIAL`; the app never uses `ACTION_CALL` and never places a call itself.

## Local emulator demo

Use only emulator accounts and fake locations. Do not configure `NOTIFICATION_ADAPTER=fcm` during this demo.

1. Check out the Member 4 branch: `git switch member4`.
2. Install Node.js 22, npm, Flutter 3.50.4 stable, Android SDK 36, and the Firebase CLI.
3. From the repository root, run `flutter pub get`.
4. Copy `tool/firebase.local.example.json` to `tool/firebase.local.json`.
5. In a terminal, run `cd functions`, `npm ci`, then `npm run serve`. The emulator uses the simulated notification adapter.
6. In another terminal at the repository root, run `flutter run --dart-define-from-file=tool/firebase.local.json`.
7. Seed demo Auth users and server-owned `users/{uid}` / `doctors/{uid}` records in the Auth and Firestore emulators. Do not use a real account, a real person, or a real location.
8. Use the callable emulator or the team's emulator seed tooling to create fake invitations and assignments. In the app's emulator-only notification test panel, enter the opaque emergency ID and simulate an invitation or patient update. The local test notification still runs the normal tap rechecks. Backend dispatch/status hooks use the simulated adapter and check the Functions emulator log for `simulated_notification`; they never send FCM.

The repository currently has a shared app shell but no completed Member 1 patient or Member 2 doctor dashboard screens. Notification taps still recheck Auth, the server role, doctor verification, invitation state, ownership, and assignment, then open a role-specific notification destination in the shared app. The assigned dashboard modules can replace that destination when they are merged.

## Checks

From `functions/`, run `npm ci`, `npm run build`, `npm test`, and `npm run lint`. With the Firebase emulators and JDK 25 installed, run `npm run test:emulator`.

From the repository root, run `flutter pub get`, `flutter analyze`, and `flutter build apk --debug --dart-define=USE_FIREBASE_EMULATORS=true`. GitHub Actions runs backend checks and builds `safepulse-demo-android-apk` as a workflow artifact.

## Manual demo matrix

Use only seeded emulator identities and simulated locations.

| Scenario | Expected result |
|---|---|
| Patient notification tap while signed out | No dashboard route opens. |
| Patient update tap while signed in as patient owner | Fresh emergency state loads and opens the patient destination. |
| Invitation tap while doctor is unverified | No route opens. |
| Invitation tap after expiry, cancellation, or another doctor accepts | A fresh invitation check blocks the stale invitation; only the assigned verified doctor may open the active assignment. |
| Two doctors accept one invitation | Backend transaction lets one doctor win; the other receives a safe unavailable result. |
| Notification permission denied | App remains usable; token registration is skipped. |
| Offline token registration or tap refresh | App remains usable; the tap is discarded if authorization cannot be rechecked. |
| Delayed invitation push | Fresh invitation list determines whether it can still be opened. |
| Duplicate push | Stable Android tag replaces the duplicate; repeated tap IDs are ignored in the running app. |
| Emergency cancellation or completion before a late tap | Tap refresh reads current state and does not show the old request as active. |
| Account sign-out | Call `signOutAndRemoveDeviceToken()` before replacing any direct `FirebaseAuth.signOut()` call; it removes the token while the current identity is available and deletes the local token. |
| 112 / 108 shortcut | Opens the dialer only. No call is started by SafePulse. |

The current environment does not have npm, Flutter, Android SDK, or two test devices installed, so those emulator, APK, and device checks still need to be run on a configured development machine.
