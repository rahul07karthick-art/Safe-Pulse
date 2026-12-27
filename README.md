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
