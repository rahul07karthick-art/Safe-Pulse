# SafePulse API contract

This is the shared contract for the patient, doctor, and backend modules. It describes a development MVP; it is not an emergency service or a production readiness claim.

## Authentication and envelope

Every callable operation requires a Firebase Authentication ID token. The server reads `users/{uid}.role`; a client supplied role is ignored. Doctor operations also check `doctors/{uid}.verificationStatus` and availability on the server. Admin operations require a server assigned `admin` role. Firebase App Check is enforced when the release environment is configured.

Requests use `{ "requestId": "<UUID>", "data": { ... } }`. The request ID is required and scoped to the authenticated UID and operation. Mutation results are committed in the same Firestore transaction as their writes. Repeating a mutation with the same ID and payload returns the original result for up to seven days. Reusing that ID with a different payload returns `IDEMPOTENCY_CONFLICT`. Read operations check current authorization and fetch fresh data on every call. An admin dispatch retry reuses the stage and invitation dedupe keys. Server timestamps, user roles, verification, assignment, search radius, and state are never accepted as authoritative client fields.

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

Only a verified assigned doctor can advance `ACCEPTED -> EN_ROUTE -> ARRIVED -> COMPLETED`; only the owning patient can cancel before completion. A task may move `SEARCHING -> NO_RESPONDER` only after the final dispatch stage has been checked. Assignments are exclusive until completion or cancellation. If the doctor can no longer respond, the patient can cancel and submit a new request.

## Operations

Client and admin callables accept the common Firebase request envelope. The private `escalateEmergency` queue handler accepts only a task payload.

| Operation | Caller | `data` fields | Result |
|---|---|---|---|
| `createEmergency` | patient | `category`, `location: { latitude, longitude, accuracyM? }`, optional `landmark`, `details` | `{ emergencyId, status: SEARCHING }` |
| `cancelEmergency` | owning patient | `emergencyId` | `{ emergencyId, status: CANCELLED }` |
| `updatePatientLocation` | owning patient | `emergencyId`, `location` | `{ emergencyId, updated: true }` |
| `updateDoctorLocation` | verified doctor | `location` | `{ updated: true }` |
| `setDoctorAvailability` | verified doctor | `available` | `{ available }` |
| `findNearbyDoctors` | backend/admin | `emergencyId` (radius comes from the current stage) | `{ doctors: [{ doctorId, distanceM }] }` |
| `dispatchEmergency` | admin | `emergencyId` | `{ status, stage, radiusKm?, invitedCount? }` |
| `escalateEmergency` | durable task only | `emergencyId`, `stage` | no response body |
| `listEmergencyInvitations` | verified doctor | `{}` | `{ invitations: [{ emergencyId, category, distanceM, expiresAt }] }` (up to 50 active invitations) |
| `acceptEmergency` | verified available doctor | `emergencyId` | `{ emergencyId, status: ACCEPTED }` |
| `declineEmergency` | invited doctor | `emergencyId` | `{ emergencyId, declined: true }` |
| `updateEmergencyStatus` | assigned doctor | `emergencyId`, `status: EN_ROUTE \| ARRIVED` | `{ emergencyId, status }` |
| `completeEmergency` | assigned doctor | `emergencyId` | `{ emergencyId, status: COMPLETED }` |
| `verifyDoctor` | admin | `doctorId`, `decision: VERIFIED \| REJECTED`, optional `reason` | `{ doctorId, verificationStatus }` |
| `getEmergency` | owning patient or assigned doctor | `emergencyId` | authorized emergency view, including assigned doctor location while active |
| `getEmergencyETA` | owning patient or assigned doctor | `emergencyId` | `{ etaSeconds }` or `{ etaSeconds: null }` |
| `registerDeviceToken` | signed-in patient, doctor, or admin | `fid`, `platform: android \| ios` | `{ registered: true }` |
| `removeDeviceToken` | signed-in installation owner | `fid` | `{ removed: true }` |

## Shared Firestore model

- `users/{uid}`: server-managed `role` (`patient`, `doctor`, `admin`), profile display fields, creation time.
- `doctors/{uid}`: registration metadata, `verificationStatus`, `available`, `activeEmergencyId`, review audit metadata. Never store verification documents in this collection.
- `doctorLocations/{uid}`: precise `{ location: { latitude, longitude, accuracyM? }, geohash, observedAt }`; readable only by trusted backend code. Stale after 2 minutes.
- `emergencies/{id}`: owner UID, status, category, precise patient location, optional landmark/details, assigned doctor UID, stage/radius, server timestamps, and terminal metadata. Precise location is returned only to the owner or assigned doctor while the emergency is active.
- `dispatchAttempts/{emergencyId}_{doctorUid}`: invitation dedupe key, stage, rounded distance in metres, status, and expiry. No precise patient location.
- `emergencyContacts/{uid}/contacts/{id}`: owner controlled contacts and consent metadata; access remains owner only.
- `deviceTokens/{uid}/tokens/{tokenHash}`: server-only Firebase Installation ID (FID), its hash, platform, timestamps, and owner UID. Clients never read or write this path. `deviceTokenOwners/{tokenHash}` is a server-only ownership index that ensures a refreshed or account-switched installation belongs to one UID at a time.
- `auditLogs/{id}`: actor, action, target IDs, outcome, and timestamp. Never include coordinates, medical detail, auth tokens, FCM tokens, FIDs, or document contents.
- `idempotency/{uid_operation_requestId}`: request hash and response, with server timestamp and a seven-day `expiresAt` TTL.
- `rateLimits/{uid_operation_window}`: short-lived operation counters with TTL enabled on `expiresAt`; documents are never client readable.

Clients cannot directly write emergency state, role, verification, assignment, task stage, or audit data. Rules deny access by default; callable functions use Admin SDK and enforce the same ownership checks. The `getEmergency` callable returns doctor coordinates only to the patient or assigned doctor while active; direct reads of `doctorLocations` stay denied.

## Dispatch and notification behavior

Search starts at 1 km, then expands to 2 km and 3 km after configurable 20-second waits. Geohash lookup supplies candidates; the backend applies Haversine distance and excludes unverified, unavailable, stale, invalid, previously invited, and ineligible doctors. A doctor can receive no more than one invitation per emergency. Acceptance uses a Firestore transaction and exactly one doctor can win. Durable Cloud Tasks re-read emergency status and stage before dispatching or escalating. Cloud Tasks uses a stable task ID for each emergency and stage. If enqueue fails, a retry can resume that stage without creating a second invitation. When the third search window ends without an acceptance, the task marks the emergency `NO_RESPONDER`. Use `listEmergencyInvitations` to refresh when push is delayed.

`NotificationAdapter.sendDoctorInvitation({ doctorId, emergencyId, category, distanceM, expiresAt })` and `sendPatientUpdate({ patientId, emergencyId, status })` are best-effort interfaces. FCM invitation copy does not include category, distance, name, location, or medical details. Patient updates are sent for `ACCEPTED`, `EN_ROUTE`, `ARRIVED`, and `COMPLETED`. Data payloads contain an opaque emergency ID, event type, stable opaque notification ID, and lifecycle status when relevant. Android uses the stable ID as a notification tag so duplicate sends replace the same notification. Delivery failure does not roll back SOS creation or state changes. Precise location is never sent in push payloads.

## Examples

```json
{ "requestId": "f61e2ef7-8e61-48a8-9c5c-f795821ad934", "data": { "category": "OTHER", "location": { "latitude": 12.9716, "longitude": 77.5946, "accuracyM": 24 }, "landmark": "Near the library" } }
```

```json
{ "ok": true, "data": { "emergencyId": "opaque-firestore-id", "status": "SEARCHING" }, "serverTime": "2026-12-27T00:00:00.000Z" }
```

## Configuration and limitations

Deploy to separate Firebase development, staging, and production projects. Enable Auth, Firestore, Functions, Storage, Cloud Tasks, App Check, and the relevant APIs; billing may be required. Configure `ROUTES_API_KEY` as a server secret with API restrictions. No credentials belong in Git. The production notification adapter is disabled unless `NOTIFICATION_ADAPTER=fcm` is explicitly configured. The Functions emulator uses a simulated adapter by default and never contacts FCM. Invitation and emergency state remain available without push. Map ETA is optional and failure returns `null`. Use emulator accounts and simulated locations only. SafePulse does not diagnose, prescribe, guarantee a responder, or replace official emergency services.

New terminal transitions remove patient coordinates, landmarks and free text immediately. Daily maintenance purges those fields from legacy terminal records after 30 days and deletes stale doctor location records. Firestore TTL expires request receipts after seven days and rate counters after two minutes. The prototype keeps emergency status and audit metadata.

Verification documents belong under `doctor-verification/{uid}/`. Before a pilot, configure a bucket lifecycle policy reflecting the review and appeal window. A privileged operator can remove specific objects from that path when a retention or deletion request falls outside the automated policy.
