# Shared Flutter App Foundation

## Intent

Create the common Flutter app at the Safe-Pulse repository root so all four team members can add their assigned modules in one project. The app should compile and provide a small common base; Member 1 owns patient features, Member 2 owns doctor features, and Member 4 owns notifications, security integration, admin support, and demo setup.

## Goals

- Keep the documented module paths: `lib/features/patient/`, `lib/features/auth/`, `lib/features/onboarding/`, `lib/features/doctor/`, `lib/features/navigation/`, `lib/core/notifications/`, and `lib/features/admin/`.
- Add app bootstrap with Material 3 and Riverpod.
- Add Firebase initialization/configuration instructions without committing real project credentials.
- Add a shared callable client matching `docs/api/contracts.md` for the backend operations already implemented by Member 3.
- Keep the app shell neutral so the module owners can add their own screens without conflicts.
- Update the root README with Flutter and Firebase setup steps.

## Non-goals

- Implement patient SOS screens or doctor workflows.
- Implement FCM delivery, admin verification UI, maps, location tracking, or production Firebase deployment.
- Change the Member 3 backend API contract.

## Approaches

- **Flutter app at repository root (chosen):** Matches the team plan's repo-relative `lib/...` paths and keeps one shared app beside the existing Firebase Functions backend.
- **Flutter app in `client/`:** Keeps Flutter files in a subdirectory, but changes every documented module path and requires the team prompts to be revised.

## Design

The root app will use Flutter/Dart, Material 3, Riverpod, Firebase Core, Auth, Firestore, Functions, Messaging, and Storage. Firebase options will come from local Dart defines until a real project configuration is supplied. A shared `EmergencyApi` implementation will wrap the backend's callable functions and retain the published `{requestId, data}` envelope. The existing Dart contract will be exposed as a local package while preserving `shared/safepulse_contract.dart` as a compatibility export. Module directories and a short ownership guide will make the handoff points explicit.

## Constraints and open setup needs

- Preserve all existing Functions, rules, and contract files.
- No production Firebase project ID, Storage bucket, or mobile app configuration is currently checked in; do not invent credentials or point the app at a live project.
- Install the official Flutter stable SDK locally. Android SDK command-line tools already exist on this machine.
- Do not add medical decision-making or claim the app replaces emergency services.
