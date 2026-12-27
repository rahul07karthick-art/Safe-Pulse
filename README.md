# SafePulse backend foundation

SafePulse is an assistive coordination prototype for connecting a patient or bystander with nearby verified doctors. Official emergency services remain the primary response route. This repository currently contains Member 3's Firebase backend and shared API contract.

## Stack and owned scope

- Firebase Authentication and Admin SDK role lookup
- Cloud Functions v2 callable operations and durable Cloud Tasks escalation
- Cloud Firestore emergency, doctor, location, dispatch, idempotency, and audit records
- Firestore and Storage deny-by-default rules
- Geohash candidate search with Haversine distance filtering
- Optional Google Routes ETA from a server secret
- Shared API contract at `docs/api/contracts.md` and Flutter client types at `shared/safepulse_contract.dart`

FCM is behind the adapter seam described in the API contract and is intentionally left for Member 4. The client application remains owned by Members 1 and 2.

## Shared Flutter app

The Flutter app now lives at the repository root. Use Flutter **3.50.4 stable** and Android SDK **36** (or a newer compatible toolchain). Its shared dependencies include Riverpod, Firebase Auth, Firestore, Functions, Messaging, and Storage. The shared app shell is in `lib/app/`; the team module paths are:

- Member 1: `lib/features/patient/`, `lib/features/auth/`, and `lib/features/onboarding/`
- Member 2: `lib/features/doctor/` and `lib/features/navigation/`
- Member 4: `lib/core/notifications/` and `lib/features/admin/`
- Shared backend client: `lib/core/api/firebase_emergency_api.dart`
- Shared Dart contract package: `shared/lib/safepulse_contract.dart` (`shared/safepulse_contract.dart` remains a compatibility export)

The app opens without Firebase configuration and shows that Firebase is disconnected. The Firebase callable client implements the shared Dart interface in `shared/safepulse_contract.dart`; each new mutation needs a unique UUID `requestId`. If a mutation's result is uncertain and you retry it, reuse the same ID and payload so the backend returns the original result instead of starting a second operation.

### Run against local Firebase emulators

1. Install Flutter 3.50.4 stable, Android SDK 36, and accept Android SDK licenses.
2. Run `flutter pub get` from the repository root.
3. Copy `tool/firebase.local.example.json` to `tool/firebase.local.json`. This local file is ignored by Git.
4. In one terminal, run `cd functions && npm ci && npm run serve` to start the Auth, Functions, Firestore, and Storage emulators.
5. In another terminal, run `flutter run --dart-define-from-file=tool/firebase.local.json`.

The example config uses the `demo-safepulse` emulator project and the Android emulator host `10.0.2.2`. It includes a demo Storage bucket name because Firebase Storage requires a bucket even when using its emulator. Cleartext traffic is enabled only in the Android debug manifest for local emulators. The demo adapter prevents real notification sends; production FCM registration uses Firebase Installation IDs (FIDs).

The sample emulator config targets the Android Emulator. To connect a physical device over a trusted development LAN, set the Auth, Functions, Firestore, and Storage emulator hosts in `firebase.json` to `0.0.0.0`, set `FIREBASE_EMULATOR_HOST` to the development machine's LAN address, and restrict firewall access to that device. Do not expose emulators on a public network. Use emulator accounts and simulated locations only.

### Connect a real Firebase development project

Set `FIREBASE_API_KEY`, `FIREBASE_APP_ID`, `FIREBASE_MESSAGING_SENDER_ID`, `FIREBASE_PROJECT_ID`, and `FIREBASE_STORAGE_BUCKET` through local `--dart-define` values. Set `USE_FIREBASE_EMULATORS` to `false` or omit it. Do not commit local Firebase settings. Keep production credentials and server secrets out of the Flutter app; client Firebase options are not authorization, and the backend remains responsible for roles and permissions.

Run `flutter analyze` and `flutter build apk --debug` from the repository root to check the shared client.

### Member 4 notifications and demo

FCM delivery, device-token ownership, notification channels, tap revalidation, and 112/108 dialer shortcuts are integrated into the shared app and backend. The emulator uses a simulated notification adapter; production delivery stays disabled unless `NOTIFICATION_ADAPTER=fcm` is explicitly configured. Never enable real FCM while exercising demo accounts or fake locations. See [Member 4 notifications and demo checklist](docs/member4-notifications-demo.md) for setup and the manual test matrix.

## Local development

1. Install Node.js 22 and the Firebase CLI.
2. For shared Firebase access, sign in with `firebase login` and use `firebase use team`. Ask the Firebase project owner to grant your Google account access. The emulator commands below use the isolated `demo-safepulse` project.
3. Run `cd functions && npm ci && npm run build && npm test && npm run lint`.
4. With JDK 25 available, run `npm run test:emulator` from `functions/` to exercise Firestore rules, SOS idempotency, admin verification, concurrent acceptance, invitation expiry, cancellation, stale GPS, escalation, task retry, and the no-responder path. The queue boundary is simulated in these tests.
5. Run `npm run serve` from `functions/` to start the local Auth, Functions and Firestore emulators.
6. For manual testing, create simulated Auth users and seed their `users/{uid}` / `doctors/{uid}` records through an emulator-only script or console. Never use real patient data or send live notifications during development.

Dispatch waits 20 seconds at each search radius by default. Set `DISPATCH_STAGE_WAIT_SECONDS` in the Functions environment to change it. Protected callables require Firebase Auth. Release builds should enable App Check (`ENFORCE_APP_CHECK=true`) after configuring a provider. Create `ROUTES_API_KEY` in Firebase Secret Manager before deploying `getEmergencyETA`; ETA failures return `null`.

## Deployment prerequisites

The shared project is `safe-pulse-e5637`. See [Firebase deployment](docs/firebase-deployment.md) for GitHub Actions authentication and the manual deployment workflow.

Separate development, staging, and production Firebase projects. Enable Authentication, Cloud Firestore, Cloud Functions, Cloud Tasks, Cloud Scheduler, Storage, App Check, and the required Google Routes API. Cloud Tasks and Maps/Routes may require a billing-enabled plan; set quotas and budget alerts. Deploy rules and functions only after emulator review.

The assigned doctor must be verified by an authorized admin workflow. Client roles and state are ignored. Exact patient location is readable only by the patient or the assigned doctor during an active emergency. Push payloads should contain only the opaque emergency ID.

This implementation is an MVP foundation, not validated for real medical emergency operations. It does not diagnose, prescribe, guarantee responder availability or push delivery, or replace official emergency services.
