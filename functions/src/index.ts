import { createHash } from "node:crypto";
import { initializeApp } from "firebase-admin/app";
import { FieldValue, getFirestore, Timestamp, type Transaction } from "firebase-admin/firestore";
import { getFunctions } from "firebase-admin/functions";
import { onDocumentCreated, onDocumentUpdated } from "firebase-functions/v2/firestore";
import { HttpsError, onCall, type CallableRequest } from "firebase-functions/v2/https";
import { onSchedule } from "firebase-functions/v2/scheduler";
import { onTaskDispatched } from "firebase-functions/v2/tasks";
import { logger, params } from "firebase-functions";
import { geohashQueryBounds, geohashForLocation } from "geofire-common";
import { z } from "zod";
import { claimEmergency, hasActiveAssignment, openInvitation } from "./dispatch.js";
import { createNotificationAdapter, tokenHash } from "./notifications.js";
import { CATEGORIES, canTransition, validLocation, type EmergencyCategory, type EmergencyStatus, type LocationInput, type NotificationAdapter, type Role } from "./types.js";

// The Tasks emulator accepts a placeholder account. Supplying it avoids a
// metadata-server lookup when running the isolated demo without credentials.
if (process.env.FUNCTIONS_EMULATOR === "true" && process.env.CLOUD_TASKS_EMULATOR_HOST) {
  initializeApp({ projectId: process.env.GCLOUD_PROJECT, serviceAccountId: "emulated-service-acct@email.com" });
} else {
  initializeApp();
}
const db = getFirestore();
const configuredWait = Number(process.env.DISPATCH_STAGE_WAIT_SECONDS ?? "20");
const radiusWait = Number.isInteger(configuredWait) && configuredWait > 0 && configuredWait <= 600 ? configuredWait : 20;
const maxLocationAgeMs = 2 * 60 * 1000;
const routesKey = params.defineSecret("ROUTES_API_KEY");

const idSchema = z.string().uuid();
const locationSchema = z.object({ latitude: z.number(), longitude: z.number(), accuracyM: z.number().optional() }).strict().refine(validLocation);
const documentId = z.string().min(1).max(128).regex(/^[^/]+$/).refine(id => id !== "." && id !== "..");
const envelopeSchema = <T extends z.ZodTypeAny>(data: T) => z.object({ requestId: idSchema, data }).strict();
const createSchema = envelopeSchema(z.object({ category: z.enum(CATEGORIES), location: locationSchema, landmark: z.string().trim().max(160).optional(), details: z.string().trim().max(500).optional() }).strict());
const emergencySchema = envelopeSchema(z.object({ emergencyId: documentId }).strict());
const statusSchema = envelopeSchema(z.object({ emergencyId: documentId, status: z.enum(["EN_ROUTE", "ARRIVED"]) }).strict());
const locationOnlySchema = envelopeSchema(z.object({ location: locationSchema }).strict());
const availabilitySchema = envelopeSchema(z.object({ available: z.boolean() }).strict());
const verifySchema = envelopeSchema(z.object({ doctorId: documentId, decision: z.enum(["VERIFIED", "REJECTED"]), reason: z.string().trim().max(500).optional() }).strict());
const invitationsSchema = envelopeSchema(z.object({}).strict());
const registerTokenSchema = envelopeSchema(z.object({ token: z.string().trim().min(20).max(4096).refine(token => !/\s/.test(token)), platform: z.enum(["android", "ios"]) }).strict());
const removeTokenSchema = envelopeSchema(z.object({ token: z.string().trim().min(20).max(4096).refine(token => !/\s/.test(token)) }).strict());

function fail(code: ConstructorParameters<typeof HttpsError>[0], message: string, retryable = false): never {
  throw new HttpsError(code, message, { ok: false, error: { code: code.toUpperCase().replaceAll("-", "_"), message, retryable } });
}

async function caller(request: CallableRequest<unknown>, allowed: Role[]): Promise<{ uid: string; role: Role }> {
  if (!request.auth) fail("unauthenticated", "Sign in to continue.");
  const uid = request.auth.uid;
  const profile = await db.collection("users").doc(uid).get();
  const role = profile.get("role") as Role | undefined;
  if (!role || !allowed.includes(role)) fail("permission-denied", "This account cannot perform that action.");
  return { uid, role };
}

function parse<T extends z.ZodTypeAny>(schema: T, value: unknown): z.infer<T> {
  const result = schema.safeParse(value);
  if (!result.success) fail("invalid-argument", "Request data is invalid.");
  return result.data;
}

function response<T>(data: T) { return { ok: true as const, data, serverTime: new Date().toISOString() }; }
function hash(value: unknown): string { return createHash("sha256").update(JSON.stringify(value)).digest("hex"); }

type DataOf<T extends z.ZodType> = z.output<T> extends { data: infer D } ? D : never;

function readCallable<T extends z.ZodType>(schema: T, roles: Role[],
    handler: (uid: string, data: DataOf<T>, requestId: string) => Promise<unknown>, secrets: string[] = []) {
  return onCall({ enforceAppCheck: process.env.ENFORCE_APP_CHECK === "true", secrets }, async request => {
    try {
      const { uid } = await caller(request, roles);
      const envelope = parse(schema, request.data) as { requestId: string; data: DataOf<T> };
      return await handler(uid, envelope.data, envelope.requestId);
    } catch (error) {
      if (error instanceof HttpsError) throw error;
      logger.error("callable_failed");
      fail("unavailable", "The service could not complete the request. Please retry.", true);
    }
  });
}

function queryCallable<T extends z.ZodType>(schema: T, roles: Role[],
    handler: (uid: string, data: DataOf<T>) => Promise<unknown>, secrets: string[] = []) {
  return readCallable(schema, roles, async (uid, data) => response(await handler(uid, data)), secrets);
}

function callable<T extends z.ZodType>(name: string, schema: T, roles: Role[],
    handler: (uid: string, data: DataOf<T>, tx: Transaction) => Promise<unknown>) {
  return readCallable(schema, roles, (uid, data, requestId) => db.runTransaction(async tx => {
    const ref = db.collection("idempotency").doc(`${uid}_${name}_${requestId}`);
    const digest = hash(data);
    const saved = await tx.get(ref);
    if (saved.exists) {
      if (saved.get("requestHash") !== digest) {
        const message = "Request ID was already used with different data.";
        throw new HttpsError("already-exists", message, { ok: false, error: { code: "IDEMPOTENCY_CONFLICT", message, retryable: false } });
      }
      if (saved.get("state") === "complete") return saved.get("envelope") ?? response(saved.get("result"));
      fail("unavailable", "This request has an unresolved result. Retry with the same request ID.", true);
    }
    const envelope = response(await handler(uid, data, tx));
    tx.create(ref, { requestHash: digest, state: "complete", envelope, expiresAt: Timestamp.fromMillis(Date.now() + 7 * 86_400_000) });
    return envelope;
  }));
}

function active(status: EmergencyStatus): boolean { return !["COMPLETED", "CANCELLED", "NO_RESPONDER"].includes(status); }
function haversineKm(a: LocationInput, b: LocationInput): number {
  const rad = Math.PI / 180; const dLat = (b.latitude - a.latitude) * rad; const dLon = (b.longitude - a.longitude) * rad;
  const n = Math.sin(dLat / 2) ** 2 + Math.cos(a.latitude * rad) * Math.cos(b.latitude * rad) * Math.sin(dLon / 2) ** 2;
  return 6371.0088 * 2 * Math.atan2(Math.sqrt(n), Math.sqrt(1 - n));
}

async function nearbyDoctors(location: LocationInput, radiusKm: number, exclude: Set<string>) {
  const bounds = geohashQueryBounds([location.latitude, location.longitude], radiusKm * 1000);
  const pages = await Promise.all(bounds.map(([start, end]) => db.collection("doctorLocations").orderBy("geohash").startAt(start).endAt(end).get()));
  const unique = new Map<string, FirebaseFirestore.QueryDocumentSnapshot>();
  pages.flatMap(page => page.docs).forEach(doc => unique.set(doc.id, doc));
  const eligible = await Promise.all([...unique.values()].map(async locationDoc => {
    const doctorId = locationDoc.id;
    if (exclude.has(doctorId)) return null;
    const [doctor, user] = await Promise.all([db.collection("doctors").doc(doctorId).get(), db.collection("users").doc(doctorId).get()]);
    const point = locationDoc.get("location") as LocationInput | undefined;
    const observed = locationDoc.get("observedAt") as Timestamp | undefined;
    if (!doctor.exists || user.get("role") !== "doctor" || !validLocation(point) || !fresh(observed) || doctor.get("activeEmergencyId") || doctor.get("verificationStatus") !== "VERIFIED" || doctor.get("available") !== true) return null;
    const distance = haversineKm(location, point);
    return distance <= radiusKm ? { doctorId, distanceM: Math.round(distance * 1000) } : null;
  }));
  return eligible.filter((value): value is { doctorId: string; distanceM: number } => value !== null).sort((a, b) => a.distanceM - b.distanceM);
}

function fresh(observed: unknown): boolean {
  return observed instanceof Timestamp && Date.now() - observed.toMillis() <= maxLocationAgeMs;
}

async function checkRateLimit(tx: Transaction, uid: string, operation: string, limit: number) {
  const windowId = Math.floor(Date.now() / 60_000);
  const ref = db.collection("rateLimits").doc(`${uid}_${operation}_${windowId}`);
  const current = await tx.get(ref);
  const count = (current.get("count") as number | undefined) ?? 0;
  if (count >= limit) fail("resource-exhausted", "Please wait before trying again.", true);
  tx.set(ref, { count: count + 1, expiresAt: Timestamp.fromMillis((windowId + 2) * 60_000) });
}

const notifications: NotificationAdapter = createNotificationAdapter(db);

export const registerDeviceToken = callable("registerDeviceToken", registerTokenSchema, ["patient", "doctor", "admin"], async (uid, input, tx) => {
  const digest = tokenHash(input.token);
  const ownerRef = db.doc(`deviceTokenOwners/${digest}`);
  const ownRef = db.doc(`deviceTokens/${uid}/tokens/${digest}`);
  const [owner, own] = await tx.getAll(ownerRef, ownRef);
  await checkRateLimit(tx, uid, "registerDeviceToken", 30);
  const previousUid = owner.get("ownerUid") as string | undefined;
  if (previousUid && previousUid !== uid) tx.delete(db.doc(`deviceTokens/${previousUid}/tokens/${digest}`));
  tx.set(ownRef, {
    tokenHash: digest,
    token: input.token,
    platform: input.platform,
    ownerUid: uid,
    updatedAt: FieldValue.serverTimestamp(),
    createdAt: own.get("createdAt") ?? FieldValue.serverTimestamp(),
  });
  tx.set(ownerRef, { tokenHash: digest, ownerUid: uid, updatedAt: FieldValue.serverTimestamp() });
  return { registered: true };
});

export const removeDeviceToken = callable("removeDeviceToken", removeTokenSchema, ["patient", "doctor", "admin"], async (uid, input, tx) => {
  const digest = tokenHash(input.token);
  const ownerRef = db.doc(`deviceTokenOwners/${digest}`);
  const ref = db.doc(`deviceTokens/${uid}/tokens/${digest}`);
  const [owner, token] = await tx.getAll(ownerRef, ref);
  await checkRateLimit(tx, uid, "removeDeviceToken", 60);
  if (token.exists && token.get("ownerUid") === uid && owner.get("ownerUid") === uid) {
    tx.delete(ref);
    tx.delete(ownerRef);
  }
  return { removed: true };
});

async function dispatch(emergencyId: string, stage: number) {
  const ref = db.collection("emergencies").doc(emergencyId);
  const emergency = await ref.get();
  if (!emergency.exists || emergency.get("status") !== "SEARCHING" || emergency.get("dispatchStage") !== stage) return { status: emergency.get("status") ?? "MISSING", stage };
  const radiusKm = [1, 2, 3][stage];
  if (emergency.get("dispatchedStage") === stage) {
    await enqueueEscalation({ emergencyId, stage: stage + 1 }, radiusWait);
    return { status: "SEARCHING", stage, radiusKm, invitedCount: 0 };
  }
  const already = await db.collection("dispatchAttempts").where("emergencyId", "==", emergencyId).get();
  const excluded = new Set(already.docs.map(doc => doc.get("doctorId") as string));
  const doctors = await nearbyDoctors(emergency.get("patientLocation") as LocationInput, radiusKm, excluded);
  let invitedCount = 0;
  for (const doctor of doctors) {
    const attemptId = `${emergencyId}_${doctor.doctorId}`;
    const attempt = db.collection("dispatchAttempts").doc(attemptId);
    const expiresAt = Timestamp.fromMillis(Date.now() + (3 - stage) * radiusWait * 1000);
    const created = await db.runTransaction(async tx => {
      const [current, existing, profile, gps, user] = await tx.getAll(
        ref, attempt, db.doc(`doctors/${doctor.doctorId}`), db.doc(`doctorLocations/${doctor.doctorId}`), db.doc(`users/${doctor.doctorId}`),
      );
      const point = gps.get("location");
      if (current.get("status") !== "SEARCHING" || current.get("dispatchStage") !== stage || existing.exists ||
          user.get("role") !== "doctor" || profile.get("verificationStatus") !== "VERIFIED" ||
          profile.get("available") !== true || profile.get("activeEmergencyId") ||
          !fresh(gps.get("observedAt")) || !validLocation(point) || await hasActiveAssignment(tx, profile)) return false;
      const distance = haversineKm(current.get("patientLocation") as LocationInput, point);
      if (distance > radiusKm) return false;
      const distanceM = Math.round(distance * 1000);
      tx.create(attempt, { emergencyId, doctorId: doctor.doctorId, stage, distanceM, expiresAt, status: "INVITED", createdAt: FieldValue.serverTimestamp() });
      return { distanceM, category: current.get("category") as EmergencyCategory };
    });
    if (created) {
      invitedCount++;
      try {
        await notifications.sendDoctorInvitation({ doctorId: doctor.doctorId, emergencyId, ...created, expiresAt: expiresAt.toDate().toISOString() });
      } catch {
        logger.warn("invitation_delivery_failed");
      }
    }
  }
  const ready = await db.runTransaction(async tx => {
    const doc = await tx.get(ref);
    if (doc.get("status") !== "SEARCHING" || doc.get("dispatchStage") !== stage) return false;
    tx.update(ref, { dispatchedStage: stage });
    return true;
  });
  if (ready) await enqueueEscalation({ emergencyId, stage: stage + 1 }, radiusWait);
  return { status: "SEARCHING", stage, radiusKm, invitedCount };
}

const escalationQueue = getFunctions().taskQueue("escalateEmergency");
async function enqueueEscalation(data: { emergencyId: string; stage: number }, scheduleDelaySeconds: number) {
  try {
    await escalationQueue.enqueue(data, { scheduleDelaySeconds, id: hash([data.emergencyId, data.stage]) });
  } catch (error) {
    if ((error as { code?: string }).code !== "functions/task-already-exists") throw error;
  }
}

export const createEmergency = callable("createEmergency", createSchema, ["patient"], async (uid, input, tx) => {
  await checkRateLimit(tx, uid, "createEmergency", 3);
  const ref = db.collection("emergencies").doc();
  tx.create(ref, { patientId: uid, category: input.category, status: "SEARCHING", patientLocation: input.location, ...(input.landmark ? { landmark: input.landmark } : {}), ...(input.details ? { details: input.details } : {}), dispatchStage: 0, createdAt: FieldValue.serverTimestamp(), updatedAt: FieldValue.serverTimestamp() });
  return { emergencyId: ref.id, status: "SEARCHING" };
});

function terminalFields() {
  return {
    completedAt: FieldValue.serverTimestamp(),
    patientLocation: FieldValue.delete(),
    landmark: FieldValue.delete(),
    details: FieldValue.delete(),
  };
}

function releaseDoctor(tx: Transaction, doctor: FirebaseFirestore.DocumentSnapshot) {
  if (doctor.exists) tx.update(doctor.ref, { activeEmergencyId: FieldValue.delete() });
  const uid = doctor.id;
  tx.delete(db.doc(`doctorLocations/${uid}`));
}

export const cancelEmergency = callable("cancelEmergency", emergencySchema, ["patient"], async (uid, { emergencyId }, tx) => {
  const ref = db.collection("emergencies").doc(emergencyId);
  const doc = await tx.get(ref);
  if (!doc.exists || doc.get("patientId") !== uid) fail("not-found", "Emergency not found.");
  if (!canTransition(doc.get("status"), "CANCELLED")) fail("failed-precondition", "This emergency cannot be cancelled now.");
  const assigned = doc.get("assignedDoctorId") as string | undefined;
  const doctor = assigned ? await tx.get(db.doc(`doctors/${assigned}`)) : undefined;
  tx.update(ref, { status: "CANCELLED", updatedAt: FieldValue.serverTimestamp(), ...terminalFields() });
  if (doctor && (!doctor.get("activeEmergencyId") || doctor.get("activeEmergencyId") === ref.id)) releaseDoctor(tx, doctor);
  return { emergencyId, status: "CANCELLED" };
});

export const updatePatientLocation = callable("updatePatientLocation", envelopeSchema(z.object({ emergencyId: documentId, location: locationSchema }).strict()), ["patient"], async (uid, input, tx) => {
  const ref = db.collection("emergencies").doc(input.emergencyId);
  const doc = await tx.get(ref);
  if (!doc.exists || doc.get("patientId") !== uid || !active(doc.get("status"))) fail("permission-denied", "Active emergency not found.");
  tx.update(ref, { patientLocation: input.location, updatedAt: FieldValue.serverTimestamp() });
  return { emergencyId: input.emergencyId, updated: true };
});

export const updateDoctorLocation = callable("updateDoctorLocation", locationOnlySchema, ["doctor"], async (uid, { location }, tx) => {
  const doctor = await tx.get(db.doc(`doctors/${uid}`));
  if (doctor.get("verificationStatus") !== "VERIFIED") fail("permission-denied", "Verified doctor account required.");
  if (doctor.get("available") !== true && !await hasActiveAssignment(tx, doctor)) {
    fail("failed-precondition", "Location updates require availability or an active assignment.");
  }
  tx.set(db.doc(`doctorLocations/${uid}`), { location, geohash: geohashForLocation([location.latitude, location.longitude]), observedAt: FieldValue.serverTimestamp() });
  return { updated: true };
});

export const setDoctorAvailability = callable("setDoctorAvailability", availabilitySchema, ["doctor"], async (uid, { available }, tx) => {
  const ref = db.doc(`doctors/${uid}`);
  const doc = await tx.get(ref);
  if (doc.get("verificationStatus") !== "VERIFIED") fail("permission-denied", "Verified doctor account required.");
  if (available && await hasActiveAssignment(tx, doc)) fail("failed-precondition", "Finish the active assignment first.");
  tx.update(ref, { available, updatedAt: FieldValue.serverTimestamp() });
  if (!available) tx.delete(db.doc(`doctorLocations/${uid}`));
  return { available };
});

export const acceptEmergency = callable("acceptEmergency", emergencySchema, ["doctor"], async (uid, { emergencyId }, tx) => {
  if (!await claimEmergency(db, uid, emergencyId, tx)) fail("failed-precondition", "This invitation is no longer available.");
  return { emergencyId, status: "ACCEPTED" };
});

export const declineEmergency = callable("declineEmergency", emergencySchema, ["doctor"], async (uid, { emergencyId }, tx) => {
  const ref = db.doc(`dispatchAttempts/${emergencyId}_${uid}`);
  const [attempt, emergency] = await tx.getAll(ref, db.doc(`emergencies/${emergencyId}`));
  if (emergency.get("status") !== "SEARCHING" || !openInvitation(attempt)) fail("not-found", "Invitation not found.");
  tx.update(ref, { status: "DECLINED", respondedAt: FieldValue.serverTimestamp() });
  return { emergencyId, declined: true };
});

async function updateAssigned(tx: Transaction, uid: string, emergencyId: string, target: EmergencyStatus) {
  const ref = db.collection("emergencies").doc(emergencyId);
  const [doc, doctor] = await tx.getAll(ref, db.doc(`doctors/${uid}`));
  if (doc.get("assignedDoctorId") !== uid || doctor.get("verificationStatus") !== "VERIFIED") {
    fail("permission-denied", "Verified assigned doctor access required.");
  }
  if (!canTransition(doc.get("status"), target)) fail("failed-precondition", "Invalid emergency state transition.");
  tx.update(ref, { status: target, updatedAt: FieldValue.serverTimestamp(), ...(target === "COMPLETED" ? terminalFields() : {}) });
  if (target === "COMPLETED" && (!doctor.get("activeEmergencyId") || doctor.get("activeEmergencyId") === ref.id)) releaseDoctor(tx, doctor);
  return { emergencyId, status: target };
}
export const updateEmergencyStatus = callable("updateEmergencyStatus", statusSchema, ["doctor"], (uid, input, tx) => updateAssigned(tx, uid, input.emergencyId, input.status));
export const completeEmergency = callable("completeEmergency", emergencySchema, ["doctor"], (uid, { emergencyId }, tx) => updateAssigned(tx, uid, emergencyId, "COMPLETED"));

export const listEmergencyInvitations = queryCallable(invitationsSchema, ["doctor"], async uid => {
  const doctor = await db.doc(`doctors/${uid}`).get();
  if (doctor.get("verificationStatus") !== "VERIFIED") fail("permission-denied", "Verified doctor account required.");
  if (doctor.get("available") !== true || doctor.get("activeEmergencyId")) return { invitations: [] };

  const attempts = await db.collection("dispatchAttempts").where("doctorId", "==", uid)
    .where("status", "==", "INVITED").where("expiresAt", ">", Timestamp.now()).limit(50).get();
  if (attempts.empty) return { invitations: [] };
  const emergencies = await db.getAll(...attempts.docs.map(attempt => db.doc(`emergencies/${attempt.get("emergencyId")}`)));
  return {
    invitations: attempts.docs.flatMap((attempt, index) => {
      const emergency = emergencies[index];
      if (emergency.get("status") !== "SEARCHING" || !openInvitation(attempt)) return [];
      return [{
        emergencyId: emergency.id,
        category: emergency.get("category"),
        distanceM: attempt.get("distanceM"),
        expiresAt: attempt.get("expiresAt").toDate().toISOString(),
      }];
    }),
  };
});

export const getEmergency = queryCallable(emergencySchema, ["patient", "doctor"], async (uid, { emergencyId }) => {
  const doc = await db.collection("emergencies").doc(emergencyId).get(); if (!doc.exists) fail("not-found", "Emergency not found.");
  const isOwner = doc.get("patientId") === uid; const assigned = doc.get("assignedDoctorId") === uid;
  if (!isOwner && !assigned) fail("permission-denied", "Emergency access denied.");
  if (assigned && !isOwner && (await db.doc(`doctors/${uid}`).get()).get("verificationStatus") !== "VERIFIED") {
    fail("permission-denied", "Verified assigned doctor access required.");
  }
  const result = doc.data()!;
  if (!active(doc.get("status"))) {
    delete result.patientLocation;
    delete result.landmark;
    delete result.details;
  }
  const view: Record<string, unknown> = { emergencyId: doc.id, ...result };
  if (doc.get("assignedDoctorId") && active(doc.get("status") as EmergencyStatus)) {
    const doctorLocation = await db.collection("doctorLocations").doc(doc.get("assignedDoctorId") as string).get();
    view.doctorLocation = fresh(doctorLocation.get("observedAt")) ? { location: doctorLocation.get("location"), observedAt: doctorLocation.get("observedAt").toDate().toISOString() } : null;
  }
  return view;
});

export const getEmergencyETA = queryCallable(emergencySchema, ["patient", "doctor"], async (uid, { emergencyId }) => {
  const doc = await db.collection("emergencies").doc(emergencyId).get();
  if (!doc.exists || (doc.get("patientId") !== uid && doc.get("assignedDoctorId") !== uid)) fail("permission-denied", "Emergency access denied.");
  if (doc.get("patientId") !== uid && (await db.doc(`doctors/${uid}`).get()).get("verificationStatus") !== "VERIFIED") {
    fail("permission-denied", "Verified assigned doctor access required.");
  }
  if (doc.get("status") !== "ACCEPTED" && doc.get("status") !== "EN_ROUTE") return { etaSeconds: null };
  if (!process.env.ROUTES_API_KEY) return { etaSeconds: null };
  // Routes lookup is optional; failures never affect emergency state or dispatch.
  try {
    const loc = doc.get("patientLocation") as LocationInput;
    const doctorLocation = await db.collection("doctorLocations").doc(doc.get("assignedDoctorId") as string).get();
    const observedAt = doctorLocation.get("observedAt") as Timestamp | undefined;
    const doctorLoc = doctorLocation.get("location") as LocationInput | undefined;
    if (!doctorLoc || !observedAt || Date.now() - observedAt.toMillis() > maxLocationAgeMs) return { etaSeconds: null };
    const apiResponse = await fetch(`https://routes.googleapis.com/directions/v2:computeRoutes`, { method: "POST", headers: { "Content-Type": "application/json", "X-Goog-FieldMask": "routes.duration", "X-Goog-Api-Key": routesKey.value() }, body: JSON.stringify({ origin: { location: { latLng: { latitude: doctorLoc.latitude, longitude: doctorLoc.longitude } } }, destination: { location: { latLng: { latitude: loc.latitude, longitude: loc.longitude } } }, travelMode: "DRIVE" }), signal: AbortSignal.timeout(4000) });
    if (!apiResponse.ok) return { etaSeconds: null };
    const data = await apiResponse.json() as { routes?: Array<{ duration?: string }> };
    const seconds = Number(data.routes?.[0]?.duration?.replace("s", "")); return { etaSeconds: Number.isFinite(seconds) ? seconds : null };
  } catch { return { etaSeconds: null }; }
}, ["ROUTES_API_KEY"]);

export const verifyDoctor = callable("verifyDoctor", verifySchema, ["admin"], async (uid, input, tx) => {
  const ref = db.collection("doctors").doc(input.doctorId);
  const doctor = await tx.get(ref);
  if (!doctor.exists) fail("not-found", "Doctor not found.");
  await checkRateLimit(tx, uid, "verifyDoctor", 20);
  tx.update(ref, { verificationStatus: input.decision, reviewedBy: uid, reviewedAt: FieldValue.serverTimestamp(),
    reviewReason: input.reason ?? FieldValue.delete(), ...(input.decision === "REJECTED" ? { available: false } : {}) });
  if (input.decision === "REJECTED") tx.delete(db.doc(`doctorLocations/${input.doctorId}`));
  tx.create(db.collection("auditLogs").doc(), { actorId: uid, action: "DOCTOR_VERIFICATION", targetId: input.doctorId, outcome: input.decision, createdAt: FieldValue.serverTimestamp() });
  return { doctorId: input.doctorId, verificationStatus: input.decision };
});

export const findNearbyDoctors = queryCallable(emergencySchema, ["admin"], async (_uid, input) => {
  const emergency = await db.collection("emergencies").doc(input.emergencyId).get();
  if (!emergency.exists || emergency.get("status") !== "SEARCHING") fail("not-found", "Searching emergency not found.");
  const attempts = await db.collection("dispatchAttempts").where("emergencyId", "==", input.emergencyId).get();
  const excluded = new Set(attempts.docs.map(doc => doc.get("doctorId") as string));
  return { doctors: await nearbyDoctors(emergency.get("patientLocation") as LocationInput, [1, 2, 3][emergency.get("dispatchStage")], excluded) };
});

export const dispatchEmergency = queryCallable(emergencySchema, ["admin"], async (_uid, input) => {
  const emergency = await db.collection("emergencies").doc(input.emergencyId).get();
  if (!emergency.exists || emergency.get("status") !== "SEARCHING") fail("failed-precondition", "Emergency is not searching.");
  return dispatch(input.emergencyId, emergency.get("dispatchStage") as number);
});

export const onEmergencyCreated = onDocumentCreated({ document: "emergencies/{emergencyId}", retry: true }, async event => {
  if (!event.data) return;
  await enqueueEscalation({ emergencyId: event.params.emergencyId, stage: 0 }, 0);
});

export const onEmergencyStatusChanged = onDocumentUpdated("emergencies/{emergencyId}", async event => {
  const change = event.data;
  if (!change || change.before.get("status") === change.after.get("status")) return;
  try {
    await notifications.sendPatientUpdate({
      patientId: change.after.get("patientId"),
      emergencyId: event.params.emergencyId,
      status: change.after.get("status"),
    });
  } catch {
    logger.warn("patient_update_delivery_failed");
  }
});

export const escalateEmergency = onTaskDispatched({ retryConfig: { maxAttempts: 10, minBackoffSeconds: 10 }, rateLimits: { maxConcurrentDispatches: 20 } }, async request => {
  const data = z.object({ emergencyId: documentId, stage: z.number().int().min(0).max(3) }).parse(request.data);
  const ref = db.collection("emergencies").doc(data.emergencyId);
  const { stage } = data;
  if (stage === 3) {
    await db.runTransaction(async tx => {
      const doc = await tx.get(ref);
      if (doc.exists && doc.get("status") === "SEARCHING" && doc.get("dispatchStage") === 2 && doc.get("dispatchedStage") === 2) tx.update(ref, { status: "NO_RESPONDER", updatedAt: FieldValue.serverTimestamp(), ...terminalFields() });
    });
    return;
  }
  const shouldDispatch = await db.runTransaction(async tx => {
    const doc = await tx.get(ref);
    if (doc.get("status") !== "SEARCHING") return false;
    const currentStage = doc.get("dispatchStage");
    if (currentStage === stage) return true;
    if (currentStage !== stage - 1 || doc.get("dispatchedStage") !== currentStage) return false;
    tx.update(ref, { dispatchStage: stage, updatedAt: FieldValue.serverTimestamp() });
    return true;
  });
  if (shouldDispatch) await dispatch(data.emergencyId, stage);
});

export const pruneSensitiveData = onSchedule({ schedule: "every 24 hours", timeZone: "UTC", retryCount: 3 }, async () => {
  const emergencyCutoff = Timestamp.fromMillis(Date.now() - 30 * 24 * 60 * 60 * 1000);
  for (const status of ["COMPLETED", "CANCELLED", "NO_RESPONDER"]) {
    let cursor: FirebaseFirestore.QueryDocumentSnapshot | undefined;
    while (true) {
      let query = db.collection("emergencies").where("status", "==", status).where("completedAt", "<=", emergencyCutoff).orderBy("completedAt").limit(400);
      if (cursor) query = query.startAfter(cursor);
      const page = await query.get();
      if (page.empty) break;
      const batch = db.batch();
      page.docs.forEach(doc => batch.update(doc.ref, { patientLocation: FieldValue.delete(), landmark: FieldValue.delete(), details: FieldValue.delete(), locationPurgedAt: FieldValue.serverTimestamp() }));
      await batch.commit();
      if (page.size < 400) break;
      cursor = page.docs.at(-1);
    }
  }
  const staleCutoff = Timestamp.fromMillis(Date.now() - maxLocationAgeMs);
  let cursor: FirebaseFirestore.QueryDocumentSnapshot | undefined;
  while (true) {
    let query = db.collection("doctorLocations").where("observedAt", "<", staleCutoff).orderBy("observedAt").limit(400);
    if (cursor) query = query.startAfter(cursor);
    const page = await query.get();
    if (page.empty) break;
    await Promise.all(page.docs.map(async doc => {
      try {
        await doc.ref.delete({ lastUpdateTime: doc.updateTime });
      } catch (error) {
        const code = (error as { code?: number }).code;
        if (code !== 5 && code !== 9) throw error;
      }
    }));
    if (page.size < 400) break;
    cursor = page.docs.at(-1);
  }
});
