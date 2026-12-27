# Shared Flutter App Foundation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Install Flutter and create a buildable shared Android Flutter app at the Safe-Pulse repository root that gives Members 1, 2, and 4 clear feature boundaries and connects to Member 3's callable API contract.

**Architecture:** Keep the existing Firebase Functions backend in place and add the Flutter package at the repository root. The app shell is deliberately neutral; Firebase is optional until a real project configuration is supplied, and a shared `EmergencyApi` implementation wraps authenticated callable functions using the existing request and response envelope.

**Tech Stack:** Flutter stable, Dart, Material 3, Riverpod, Firebase Core, Firebase Auth, Firebase Cloud Functions.

**Spec:** `docs/superpowers/specs/2026-12-27-shared-flutter-app-design.md`

## Global Constraints

- Preserve existing Functions, Firestore/Storage rules, indexes, and `docs/api/contracts.md`.
- The Flutter package lives at repo root so team paths remain `lib/features/...`.
- Do not invent Firebase project credentials or commit local Firebase configuration.
- Members 1, 2, and 4 own their documented feature modules; this task adds only the shared base.
- Firebase callable requests retain `{requestId, data}` and successful/error response envelopes from the API contract.
- No tests are added or run; use Flutter analysis and an Android build as available.

## Review Focus

- Missing Firebase options including Storage bucket: app still opens a clear setup state and does not call Firebase; verify via analyzer and a no-config launch if a device is available.
- Malformed callable success or HttpsError response: client returns a safe API error rather than throwing a cast error; inspect mapping and run analyzer.
- Backend HttpsError: preserve code/message/retryable details; inspect mapping against the documented envelope.
- Emulator host and debug transport settings: do not enable emulators implicitly, allow emulator HTTP only in debug, and document LAN binding; inspect manifest and setup docs.
- Android project coexistence: preserve root Firebase files and verify `flutter build apk --debug`.

---

### Task 1: Install Flutter and scaffold the root app

**Files:**
- Create/update local Flutter SDK under `/home/joyboy/.local/share/flutter` and shell PATH.
- Create: `pubspec.yaml`, `analysis_options.yaml`, `lib/main.dart`, `lib/app/safepulse_app.dart`, `lib/app/app_theme.dart`, `android/`.
- Modify: `.gitignore`.

**Interfaces:**
- Produces the root Flutter package `safepulse` and `SafePulseApp` bootstrap.
- The shell launches without a Firebase project and displays whether Firebase is configured.

- [ ] Install the verified current stable Linux Flutter SDK, add it to PATH, and confirm `flutter doctor` can see the existing Android SDK.
- [ ] Create Android-only Flutter project files at the repository root without replacing existing backend files.
- [ ] Add Riverpod and Firebase package dependencies using the Flutter package manager.
- [ ] Build a small Material 3 shared shell with patient, doctor, and integration ownership placeholders.
- [ ] Run `flutter analyze` and `flutter build apk --debug`; resolve issues caused by this task.

### Task 2: Add Firebase bootstrap and the shared callable client

**Files:**
- Create: `lib/core/firebase/firebase_bootstrap.dart`.
- Create: `lib/core/api/firebase_emergency_api.dart`.
- Modify: `lib/main.dart`.
- Reuse: `shared/safepulse_contract.dart` and `docs/api/contracts.md`.

**Interfaces:**
- `FirebaseBootstrap.initialize()` initializes Firebase only when complete `FIREBASE_*` dart defines are supplied and enables Auth, Functions, Firestore, and Storage emulators only when explicitly requested.
- `FirebaseEmergencyApi` implements `EmergencyApi` from the shared Dart contract and sends each request as `{requestId, data}` to the matching callable function.
- Callable failures map to `ApiError` using Firebase callable error details, with a safe fallback for absent/malformed details.

- [ ] Initialize Firebase before `runApp` when configured; allow the shell to open without Firebase settings.
- [ ] Add opt-in Auth and Functions emulator routing; never point the app at a live project by default.
- [ ] Implement the callable adapter for existing contract methods and map success/error envelopes.
- [ ] Run `flutter analyze` and the Android debug build.

### Task 3: Document team ownership and setup

**Files:**
- Modify: `README.md`.
- Create: `lib/features/patient/README.md`, `lib/features/doctor/README.md`, `lib/features/admin/README.md`, `lib/core/notifications/README.md`.
- Also create: `lib/features/auth/README.md`, `lib/features/onboarding/README.md`, and `lib/features/navigation/README.md`.

**Interfaces:**
- The README gives exact install, Firebase configuration, emulator, and run commands.
- Each module README names its owner and allowed scope without redefining shared backend contracts.

- [ ] Document Android SDK, Flutter, Firebase option setup, emulator flags, and run/build commands.
- [ ] Document member module paths and the shared API/service seams.
- [ ] Check `git diff --check`, verify root backend files remain present, and inspect the final diff.
- [ ] Commit the Flutter foundation and push it to the team branch and `develop` so teammates can branch from it.

## Rulings

- **Ruling:** expose the Dart contract as a local package under `shared/lib/` and keep `shared/safepulse_contract.dart` as a compatibility export — direct Flutter imports from `lib/` to the sibling repository directory failed analysis even though the file exists, while the local package is analyzable and preserves one canonical source — cost if wrong: contributors should edit `shared/lib/safepulse_contract.dart`; the old path remains an export for existing imports.
- **Final review: minor (deferred):** the older README local development step lists Auth, Functions, and Firestore but omits Storage, which the updated `npm run serve` now starts. The Flutter setup section above has the complete list; this is a documentation inconsistency with no effect on emulator startup.
