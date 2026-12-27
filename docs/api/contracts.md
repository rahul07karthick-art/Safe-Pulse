# SafePulse API contract

This is the shared contract for the patient, doctor, and backend modules. It describes a development MVP; it is not an emergency service or a production readiness claim.

## Authentication and envelope

Every callable operation requires a Firebase Authentication ID token. The server reads `users/{uid}.role`; a client supplied role is ignored. Doctor operations also check `doctors/{uid}.verificationStatus` and availability on the server. Admin operations require a server assigned `admin` role. Firebase App Check is enforced when the release environment is configured.

Requests use `{ "requestId": "<UUID>", "data": { ... } }`. The request ID is required and scoped to the authenticated UID and operation. Repeating the same ID and payload returns the saved result; reusing it with a different payload returns `IDEMPOTENCY_CONFLICT`. Server timestamps, user roles, verification, assignment, search radius, and state are never accepted as authoritative client fields.

Success: `{ "ok": true, "data": { ... }, "serverTime": "<ISO-8601>" }`.

Error: `{ "ok": false, "error": { "code": "PERMISSION_DENIED", "message": "Not allowed", "retryable": false } }`.

Callable errors use Firebase `HttpsError` codes and include the same error envelope in `details`. Clients should treat `serverTime` as authoritative.

## Enums and state machine

Emergency states: `SEARCHING`, `ACCEPTED`, `EN_ROUTE`, `ARRIVED`, `COMPLETED`, `CANCELLED`, `NO_RESPONDER`. Categories: `CARDIAC`, `CHEST_PAIN`, `STROKE`, `ALLERGIC_REACTION`, `ROAD_ACCIDENT`, `BREATHING`, `OTHER`.

```text
SEARCHING -> ACCEPTED | CANCELLED | NO_RESPONDER
ACCEPTED  -> EN_ROUTE | CANCELLED
EN_ROUTE  -> ARRIVED | CANCELLED
ARRIVED   -> COMPLETED | CANCELLED
COMPLETED, CANCELLED, NO_RESPONDER -> terminal
```

Only a verified assigned doctor can advance `ACCEPTED -> EN_ROUTE -> ARRIVED -> COMPLETED`; only the owning patient can cancel before completion. An admin can perform an audited correction through a separate protected workflow. A task may move `SEARCHING -> NO_RESPONDER` only after the final dispatch stage has been checked. Reassignment is not part of this initial contract.

## Operations

All operations below are authenticated callable functions and accept the common request envelope.

| Operation | Caller | `data` fields | Result |
|---|---|---|---|
| `createEmergency` | patient | `category`, `location: { latitude, longitude, accuracyM? }`, optional `landmark`, `details` | `{ emergencyId, status: SEARCHING }` |
| `cancelEmergency` | owning patient | `emergencyId` | `{ emergencyId, status: CANCELLED }` |
| `updatePatientLocation` | owning patient | `emergencyId`, `location` | `{ emergencyId, updated: true }` |
| `updateDoctorLocation` | verified doctor | `location` | `{ updated: true }` |
| `setDoctorAvailability` | verified doctor | `available` | `{ available }` |
| `findNearbyDoctors` | backend/admin | `emergencyId`, optional `radiusKm` for internal use only | `{ doctors: [{ doctorId, distanceM }] }` |
| `dispatchEmergency` | backend only | `emergencyId`, `stage` | `{ invitedCount, stage }` |
| `escalateEmergency` | durable task only | `emergencyId`, `stage` | `{ status, stage }` |
| `acceptEmergency` | verified available doctor | `emergencyId` | `{ emergencyId, status: ACCEPTED }` |
| `declineEmergency` | invited doctor | `emergencyId` | `{ emergencyId, declined: true }` |
| `updateEmergencyStatus` | assigned doctor | `emergencyId`, `status: EN_ROUTE \| ARRIVED` | `{ emergencyId, status }` |
| `completeEmergency` | assigned doctor | `emergencyId` | `{ emergencyId, status: COMPLETED }` |
| `verifyDoctor` | admin | `doctorId`, `decision: VERIFIED \| REJECTED`, optional `reason` | `{ doctorId, verificationStatus }` |
| `getEmergency` | owning patient or assigned doctor | `emergencyId` | authorized emergency view, including assigned doctor location while active |
| `getEmergencyETA` | owning patient or assigned doctor | `emergencyId` | `{ etaSeconds }` or `{ etaSeconds: null }` |

## Shared Firestore model

- `users/{uid}`: server-managed `role` (`patient`, `doctor`, `admin`), profile display fields, creation time.
- `doctors/{uid}`: registration metadata, `verificationStatus`, `available`, review audit metadata. Never store verification documents in this collection.
- `doctorLocations/{uid}`: precise `{ latitude, longitude, accuracyM, geohash, observedAt }`; readable only by trusted backend code. Stale after 2 minutes.
- `emergencies/{id}`: owner UID, status, category, precise patient location, optional landmark/details, assigned doctor UID, stage/radius, server timestamps, and terminal metadata. Precise location is returned only to the owner or assigned doctor while the emergency is active.
- `dispatchAttempts/{emergencyId}_{doctorUid}`: invitation dedupe key, stage, status, timestamps. No precise patient location.
- `emergencyContacts/{uid}/contacts/{id}`: owner controlled contacts and consent metadata; access remains owner only.
- `deviceTokens/{uid}/tokens/{tokenHash}`: token hash, platform, timestamps. FCM adapter owns token delivery and invalid-token cleanup.
- `auditLogs/{id}`: actor, action, target IDs, outcome, and timestamp. Never include coordinates, medical detail, auth tokens, FCM tokens, or document contents.
- `idempotency/{uid_operation_requestId}`: request hash and response, with server timestamp and a seven-day `expiresAt` TTL.
- `rateLimits/{uid_operation_window}`: short-lived operation counters with TTL enabled on `expiresAt`; documents are never client readable.

Clients cannot directly write emergency state, role, verification, assignment, task stage, or audit data. Rules deny access by default; callable functions use Admin SDK and enforce the same ownership checks. The `getEmergency` callable returns doctor coordinates only to the patient or assigned doctor while active; direct reads of `doctorLocations` stay denied.

## Dispatch and notification behavior

Search starts at 1 km, then expands to 2 km and 3 km after configurable 20-second waits. Geohash lookup supplies candidates; the backend applies Haversine distance and excludes unverified, unavailable, stale, invalid, previously invited, and ineligible doctors. A doctor can receive no more than one invitation per emergency. Acceptance uses a Firestore transaction and exactly one doctor can win. Durable Cloud Tasks re-read emergency status and stage before dispatching or escalating. No in-memory timers are used.

`NotificationAdapter.sendDoctorInvitation({ doctorId, emergencyId, category, distanceM, expiresAt })` and `sendPatientUpdate({ patientId, emergencyId, status })` are best-effort interfaces. Push payloads contain only opaque IDs and minimal alert text. Delivery failure does not roll back SOS creation or state changes. Precise location is never sent in push payloads.

## Examples

```json
{ "requestId": "f61e2ef7-8e61-48a8-9c5c-f795821ad934", "data": { "category": "OTHER", "location": { "latitude": 12.9716, "longitude": 77.5946, "accuracyM": 24 }, "landmark": "Near the library" } }
```

```json
{ "ok": true, "data": { "emergencyId": "opaque-firestore-id", "status": "SEARCHING" }, "serverTime": "2026-12-27T00:00:00.000Z" }
```

## Configuration and limitations

Deploy to separate Firebase development, staging, and production projects. Enable Auth, Firestore, Functions, Storage, Cloud Tasks, App Check, and the relevant APIs; billing may be required. Configure `ROUTES_API_KEY` as a server secret with API restrictions. No credentials belong in Git. The FCM adapter is injected by the notification owner; absent that adapter, dispatch is recorded but push is unavailable. Map ETA is optional and failure returns `null`. Use emulator accounts and simulated locations only. SafePulse does not diagnose, prescribe, guarantee a responder, or replace official emergency services.

`pruneSensitiveData` runs daily: it deletes stale doctor location documents after the two-minute freshness window and purges precise patient coordinates, landmark, and free-text details 30 days after a terminal state. Emergency status and non-sensitive operational metadata remain for audit. Configure Firestore TTL for `idempotency.expiresAt` (seven days) and `rateLimits.expiresAt` (two-minute windows), as declared in `firestore.indexes.json`.
