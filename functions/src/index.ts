import { createHash } from "node:crypto";
import { initializeApp } from "firebase-admin/app";
import { FieldValue, getFirestore, Timestamp } from "firebase-admin/firestore";
import { getFunctions } from "firebase-admin/functions";
import { onDocumentCreated } from "firebase-functions/v2/firestore";
import { HttpsError, onCall, type CallableRequest } from "firebase-functions/v2/https";
import { onSchedule } from "firebase-functions/v2/scheduler";
import { onTaskDispatched } from "firebase-functions/v2/tasks";
import { logger, params } from "firebase-functions";
import { geohashQueryBounds, geohashForLocation } from "geofire-common";
import { z } from "zod";
import { CATEGORIES, canTransition, validLocation, type EmergencyCategory, type EmergencyStatus, type LocationInput, type Role } from "./types.js";

initializeApp();
const db = getFirestore();
const radiusWait = Number(process.env.DISPATCH_STAGE_WAIT_SECONDS ?? "20");
const maxLocationAgeMs = 2 * 60 * 1000;
const routesKey = params.defineSecret("ROUTES_API_KEY");

const idSchema = z.string().uuid();
const locationSchema = z.custom<LocationInput>(validLocation, "Invalid coordinates or GPS accuracy");
const envelopeSchema = <T extends z.ZodTypeAny>(data: T) => z.object({ requestId: idSchema, data }).strict();
const createSchema = envelopeSchema(z.object({ category: z.enum(CATEGORIES), location: locationSchema, landmark: z.string().trim().max(160).optional(), details: z.string().trim().max(500).optional() }).strict());
const emergencySchema = envelopeSchema(z.object({ emergencyId: z.string().min(1).max(128) }).strict());
const statusSchema = envelopeSchema(z.object({ emergencyId: z.string().min(1).max(128), status: z.enum(["EN_ROUTE", "ARRIVED"]) }).strict());
const locationOnlySchema = envelopeSchema(z.object({ location: locationSchema }).strict());
const availabilitySchema = envelopeSchema(z.object({ available: z.boolean() }).strict());
const verifySchema = envelopeSchema(z.object({ doctorId: z.string().min(1).max(128), decision: z.enum(["VERIFIED", "REJECTED"]), reason: z.string().trim().max(500).optional() }).strict());
const nearbySchema = envelopeSchema(z.object({ emergencyId: z.string().min(1), radiusKm: z.number().min(0.1).max(3).default(3) }).strict());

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

async function idempotent<T>(uid: string, operation: string, requestId: string, payload: unknown, action: () => Promise<T>): Promise<T> {
  const ref = db.collection("idempotency").doc(`${uid}_${operation}_${requestId}`);
  const digest = hash(payload);
  const existing = await ref.get();
  if (existing.exists) {
    if (existing.get("requestHash") !== digest) fail("already-exists", "Request ID was already used with different data.");
    if (existing.get("state") === "complete") return existing.get("result") as T;
    fail("unavailable", "The same request is still processing. Retry with the same request ID.", true);
  }
  await db.runTransaction(async tx => {
    const again = await tx.get(ref);
    if (again.exists) fail("unavailable", "The same request is already processing. Retry shortly.", true);
    tx.create(ref, { requestHash: digest, state: "processing", createdAt: FieldValue.serverTimestamp(), expiresAt: Timestamp.fromMillis(Date.now() + 7 * 24 * 60 * 60 * 1000) });
  });
  try {
    const result = await action();
    await ref.update({ state: "complete", result, completedAt: FieldValue.serverTimestamp(), expiresAt: Timestamp.fromMillis(Date.now() + 7 * 24 * 60 * 60 * 1000) });
    return result;
  } catch (error) {
    await ref.delete().catch(() => undefined);
    throw error;
  }
}

type DataOf<T extends z.ZodType> = z.output<T> extends { data: infer D } ? D : never;
function callable<T extends z.ZodType>(name: string, schema: T, roles: Role[], handler: (uid: string, data: DataOf<T>) => Promise<unknown>, options: { secrets?: string[] } = {}) {
  return onCall({ enforceAppCheck: process.env.ENFORCE_APP_CHECK === "true", secrets: options.secrets }, async request => {
    const { uid } = await caller(request, roles);
    const envelope = parse(schema, request.data) as { requestId: string; data: DataOf<T> };
    const result = await idempotent(uid, name, envelope.requestId, envelope.data, () => handler(uid, envelope.data));
    return response(result);
  });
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
    if (!doctor.exists || !user.exists || !point || !observed || Date.now() - observed.toMillis() > maxLocationAgeMs || doctor.get("verificationStatus") !== "VERIFIED" || doctor.get("available") !== true) return null;
    const distance = haversineKm(location, point);
    return distance <= radiusKm ? { doctorId, distanceM: Math.round(distance * 1000) } : null;
  }));
  return eligible.filter((value): value is { doctorId: string; distanceM: number } => value !== null).sort((a, b) => a.distanceM - b.distanceM);
}

async function checkSosRateLimit(uid: string) {
  const windowId = Math.floor(Date.now() / 60_000);
  const ref = db.collection("rateLimits").doc(`${uid}_createEmergency_${windowId}`);
  await db.runTransaction(async tx => {
    const current = await tx.get(ref);
    const count = (current.get("count") as number | undefined) ?? 0;
    if (count >= 3) fail("resource-exhausted", "Please wait before creating another emergency.");
    tx.set(ref, { count: count + 1, expiresAt: Timestamp.fromMillis((windowId + 2) * 60_000) });
  });
}

async function sendInvitation(doctorId: string, emergencyId: string, category: EmergencyCategory, distanceM: number) {
  // Notification delivery is intentionally an adapter seam owned by Member 4.
  logger.info("doctor_invitation_ready", { doctorId, emergencyId, category, distanceM });
}

async function dispatch(emergencyId: string, stage: number) {
  const ref = db.collection("emergencies").doc(emergencyId);
  const emergency = await ref.get();
  if (!emergency.exists || emergency.get("status") !== "SEARCHING" || emergency.get("dispatchStage") !== stage) return { status: emergency.get("status") ?? "MISSING", stage };
  if (stage > 2) {
    await ref.update({ status: "NO_RESPONDER", updatedAt: FieldValue.serverTimestamp(), completedAt: FieldValue.serverTimestamp() });
    return { status: "NO_RESPONDER", stage };
  }
  const radiusKm = [1, 2, 3][stage];
  const already = await db.collection("dispatchAttempts").where("emergencyId", "==", emergencyId).get();
  const excluded = new Set(already.docs.map(doc => doc.get("doctorId") as string));
  const doctors = await nearbyDoctors(emergency.get("patientLocation") as LocationInput, radiusKm, excluded);
  let invitedCount = 0;
  for (const doctor of doctors) {
    const attemptId = `${emergencyId}_${doctor.doctorId}`;
    const attempt = db.collection("dispatchAttempts").doc(attemptId);
    let created = false;
    try {
      await db.runTransaction(async tx => {
        const [current, existing] = await Promise.all([tx.get(ref), tx.get(attempt)]);
        if (current.get("status") !== "SEARCHING" || current.get("dispatchStage") !== stage || existing.exists) return;
        tx.create(attempt, { emergencyId, doctorId: doctor.doctorId, stage, status: "INVITED", createdAt: FieldValue.serverTimestamp() });
        created = true;
      });
      if (created) {
        await sendInvitation(doctor.doctorId, emergencyId, emergency.get("category") as EmergencyCategory, doctor.distanceM);
        invitedCount++;
      }
    } catch { logger.error("dispatch_attempt_failed", { emergencyId, doctorId: doctor.doctorId, stage }); }
  }
  await db.collection("dispatchAttempts").doc(`${emergencyId}_stage_${stage}`).set({ emergencyId, type: "stage", stage, invitedCount, updatedAt: FieldValue.serverTimestamp() }, { merge: true });
  if (stage < 3) {
    await enqueueEscalation({ emergencyId, stage: stage + 1 }, radiusWait);
  }
  return { status: "SEARCHING", stage, radiusKm, invitedCount };
}

const escalationQueue = getFunctions().taskQueue("escalateEmergency");
async function enqueueEscalation(data: { emergencyId: string; stage: number }, scheduleDelaySeconds: number) {
  await escalationQueue.enqueue(data, { scheduleDelaySeconds });
}

export const createEmergency = callable("createEmergency", createSchema, ["patient"], async (uid, input) => {
  await checkSosRateLimit(uid);
  const ref = db.collection("emergencies").doc();
  await ref.create({ patientId: uid, category: input.category, status: "SEARCHING", patientLocation: input.location, ...(input.landmark ? { landmark: input.landmark } : {}), ...(input.details ? { details: input.details } : {}), dispatchStage: 0, createdAt: FieldValue.serverTimestamp(), updatedAt: FieldValue.serverTimestamp() });
  return { emergencyId: ref.id, status: "SEARCHING" };
});

export const cancelEmergency = callable("cancelEmergency", emergencySchema, ["patient"], async (uid, { emergencyId }) => {
  const ref = db.collection("emergencies").doc(emergencyId);
  await db.runTransaction(async tx => {
    const doc = await tx.get(ref);
    if (!doc.exists || doc.get("patientId") !== uid) fail("not-found", "Emergency not found.");
    const from = doc.get("status") as EmergencyStatus;
    if (!canTransition(from, "CANCELLED")) fail("failed-precondition", "This emergency cannot be cancelled now.");
    tx.update(ref, { status: "CANCELLED", updatedAt: FieldValue.serverTimestamp(), completedAt: FieldValue.serverTimestamp() });
    const assignedDoctorId = doc.get("assignedDoctorId") as string | undefined;
    if (assignedDoctorId) tx.delete(db.collection("doctorLocations").doc(assignedDoctorId));
  });
  return { emergencyId, status: "CANCELLED" };
});

export const updatePatientLocation = callable("updatePatientLocation", envelopeSchema(z.object({ emergencyId: z.string().min(1), location: locationSchema }).strict()), ["patient"], async (uid, input) => {
  const ref = db.collection("emergencies").doc(input.emergencyId); const doc = await ref.get();
  if (!doc.exists || doc.get("patientId") !== uid || !active(doc.get("status") as EmergencyStatus)) fail("permission-denied", "Active emergency not found.");
  await ref.update({ patientLocation: input.location, updatedAt: FieldValue.serverTimestamp() }); return { emergencyId: input.emergencyId, updated: true };
});

export const updateDoctorLocation = callable("updateDoctorLocation", locationOnlySchema, ["doctor"], async (uid, { location }) => {
  const doctorRef = db.collection("doctors").doc(uid); const doctor = await doctorRef.get();
  if (!doctor.exists || doctor.get("verificationStatus") !== "VERIFIED") fail("permission-denied", "Verified doctor account required.");
  if (doctor.get("available") !== true) {
    const assigned = await db.collection("emergencies").where("assignedDoctorId", "==", uid).where("status", "in", ["ACCEPTED", "EN_ROUTE", "ARRIVED"]).limit(1).get();
    if (assigned.empty) fail("failed-precondition", "Location updates require availability or an active assignment.");
  }
  await db.collection("doctorLocations").doc(uid).set({ location, geohash: geohashForLocation([location.latitude, location.longitude]), accuracyM: location.accuracyM ?? null, observedAt: FieldValue.serverTimestamp() });
  return { updated: true };
});

export const setDoctorAvailability = callable("setDoctorAvailability", availabilitySchema, ["doctor"], async (uid, { available }) => {
  const ref = db.collection("doctors").doc(uid); const doc = await ref.get();
  if (!doc.exists || doc.get("verificationStatus") !== "VERIFIED") fail("permission-denied", "Verified doctor account required.");
  await ref.update({ available, updatedAt: FieldValue.serverTimestamp() });
  if (!available) await db.collection("doctorLocations").doc(uid).delete().catch(() => undefined);
  return { available };
});

export const acceptEmergency = callable("acceptEmergency", emergencySchema, ["doctor"], async (uid, { emergencyId }) => {
  const emergencyRef = db.collection("emergencies").doc(emergencyId); const doctorRef = db.collection("doctors").doc(uid); const attemptRef = db.collection("dispatchAttempts").doc(`${emergencyId}_${uid}`);
  await db.runTransaction(async tx => {
    const [emergency, doctor, attempt] = await Promise.all([tx.get(emergencyRef), tx.get(doctorRef), tx.get(attemptRef)]);
    if (!emergency.exists || !doctor.exists || emergency.get("status") !== "SEARCHING" || doctor.get("verificationStatus") !== "VERIFIED" || doctor.get("available") !== true || !attempt.exists || attempt.get("status") !== "INVITED") fail("failed-precondition", "This invitation is no longer available.");
    tx.update(emergencyRef, { status: "ACCEPTED", assignedDoctorId: uid, acceptedAt: FieldValue.serverTimestamp(), updatedAt: FieldValue.serverTimestamp() });
    tx.update(attemptRef, { status: "ACCEPTED", respondedAt: FieldValue.serverTimestamp() });
    tx.update(doctorRef, { available: false, updatedAt: FieldValue.serverTimestamp() });
  });
  return { emergencyId, status: "ACCEPTED" };
});

export const declineEmergency = callable("declineEmergency", emergencySchema, ["doctor"], async (uid, { emergencyId }) => {
  const ref = db.collection("dispatchAttempts").doc(`${emergencyId}_${uid}`); const attempt = await ref.get();
  if (!attempt.exists || attempt.get("status") !== "INVITED") fail("not-found", "Invitation not found.");
  await ref.update({ status: "DECLINED", respondedAt: FieldValue.serverTimestamp() }); return { emergencyId, declined: true };
});

async function updateAssigned(uid: string, emergencyId: string, target: EmergencyStatus) {
  const ref = db.collection("emergencies").doc(emergencyId);
  await db.runTransaction(async tx => {
    const doc = await tx.get(ref); if (!doc.exists || doc.get("assignedDoctorId") !== uid) fail("permission-denied", "Assigned doctor access required.");
    if (!canTransition(doc.get("status") as EmergencyStatus, target)) fail("failed-precondition", "Invalid emergency state transition.");
    tx.update(ref, { status: target, updatedAt: FieldValue.serverTimestamp(), ...(target === "COMPLETED" ? { completedAt: FieldValue.serverTimestamp() } : {}) });
    if (target === "COMPLETED") tx.delete(db.collection("doctorLocations").doc(uid));
  });
}
export const updateEmergencyStatus = callable("updateEmergencyStatus", statusSchema, ["doctor"], async (uid, input) => { await updateAssigned(uid, input.emergencyId, input.status); return { emergencyId: input.emergencyId, status: input.status }; });
export const completeEmergency = callable("completeEmergency", emergencySchema, ["doctor"], async (uid, { emergencyId }) => { await updateAssigned(uid, emergencyId, "COMPLETED"); return { emergencyId, status: "COMPLETED" }; });

export const getEmergency = callable("getEmergency", emergencySchema, ["patient", "doctor"], async (uid, { emergencyId }) => {
  const doc = await db.collection("emergencies").doc(emergencyId).get(); if (!doc.exists) fail("not-found", "Emergency not found.");
  const isOwner = doc.get("patientId") === uid; const assigned = doc.get("assignedDoctorId") === uid;
  if (!isOwner && !assigned) fail("permission-denied", "Emergency access denied.");
  const result = doc.data()!;
  if (!isOwner && (!assigned || !active(doc.get("status") as EmergencyStatus))) delete result.patientLocation;
  const view: Record<string, unknown> = { emergencyId: doc.id, ...result };
  if (doc.get("assignedDoctorId") && active(doc.get("status") as EmergencyStatus)) {
    const doctorLocation = await db.collection("doctorLocations").doc(doc.get("assignedDoctorId") as string).get();
    view.doctorLocation = doctorLocation.exists ? { location: doctorLocation.get("location"), observedAt: doctorLocation.get("observedAt") } : null;
  }
  return view;
});

export const getEmergencyETA = callable("getEmergencyETA", emergencySchema, ["patient", "doctor"], async (uid, { emergencyId }) => {
  const doc = await db.collection("emergencies").doc(emergencyId).get();
  if (!doc.exists || (doc.get("patientId") !== uid && doc.get("assignedDoctorId") !== uid)) fail("permission-denied", "Emergency access denied.");
  if (doc.get("status") !== "ACCEPTED" && doc.get("status") !== "EN_ROUTE") return { etaSeconds: null };
  if (!process.env.ROUTES_API_KEY) return { etaSeconds: null };
  // Routes lookup is optional; failures never affect emergency state or dispatch.
  try {
    const loc = doc.get("patientLocation") as LocationInput;
    const doctorLocation = await db.collection("doctorLocations").doc(doc.get("assignedDoctorId") as string).get();
    const observedAt = doctorLocation.get("observedAt") as Timestamp | undefined;
    const doctorLoc = doctorLocation.get("location") as LocationInput | undefined;
    if (!doctorLoc || !observedAt || Date.now() - observedAt.toMillis() > maxLocationAgeMs) return { etaSeconds: null };
    const apiResponse = await fetch(`https://routes.googleapis.com/directions/v2:computeRoutes?key=${routesKey.value()}`, { method: "POST", headers: { "Content-Type": "application/json", "X-Goog-FieldMask": "routes.duration" }, body: JSON.stringify({ origin: { location: { latLng: { latitude: doctorLoc.latitude, longitude: doctorLoc.longitude } } }, destination: { location: { latLng: { latitude: loc.latitude, longitude: loc.longitude } } }, travelMode: "DRIVE" }) });
    if (!apiResponse.ok) return { etaSeconds: null };
    const data = await apiResponse.json() as { routes?: Array<{ duration?: string }> };
    const seconds = Number(data.routes?.[0]?.duration?.replace("s", "")); return { etaSeconds: Number.isFinite(seconds) ? seconds : null };
  } catch { return { etaSeconds: null }; }
}, { secrets: ["ROUTES_API_KEY"] });

export const verifyDoctor = callable("verifyDoctor", verifySchema, ["admin"], async (uid, input) => {
  await db.runTransaction(async tx => {
    const ref = db.collection("doctors").doc(input.doctorId); const doctor = await tx.get(ref);
    if (!doctor.exists) fail("not-found", "Doctor not found.");
    tx.update(ref, { verificationStatus: input.decision, reviewedBy: uid, reviewedAt: FieldValue.serverTimestamp(), ...(input.reason ? { reviewReason: input.reason } : {}) });
    const audit = db.collection("auditLogs").doc(); tx.create(audit, { actorId: uid, action: "DOCTOR_VERIFICATION", targetId: input.doctorId, outcome: input.decision, createdAt: FieldValue.serverTimestamp() });
  });
  return { doctorId: input.doctorId, verificationStatus: input.decision };
});

export const findNearbyDoctors = callable("findNearbyDoctors", nearbySchema, ["admin"], async (_uid, input) => {
  const emergency = await db.collection("emergencies").doc(input.emergencyId).get();
  if (!emergency.exists || emergency.get("status") !== "SEARCHING") fail("not-found", "Searching emergency not found.");
  const attempts = await db.collection("dispatchAttempts").where("emergencyId", "==", input.emergencyId).get();
  const excluded = new Set(attempts.docs.map(doc => doc.get("doctorId") as string));
  return { doctors: await nearbyDoctors(emergency.get("patientLocation") as LocationInput, input.radiusKm, excluded) };
});

export const dispatchEmergency = callable("dispatchEmergency", emergencySchema, ["admin"], async (_uid, input) => {
  const emergency = await db.collection("emergencies").doc(input.emergencyId).get();
  if (!emergency.exists || emergency.get("status") !== "SEARCHING") fail("failed-precondition", "Emergency is not searching.");
  return dispatch(input.emergencyId, emergency.get("dispatchStage") as number);
});

export const onEmergencyCreated = onDocumentCreated({ document: "emergencies/{emergencyId}", retry: true }, async event => {
  if (!event.data) return;
  await enqueueEscalation({ emergencyId: event.params.emergencyId, stage: 0 }, 0);
});

export const escalateEmergency = onTaskDispatched({ retryConfig: { maxAttempts: 10, minBackoffSeconds: 10 }, rateLimits: { maxConcurrentDispatches: 20 } }, async request => {
  const data = request.data as { emergencyId?: string; stage?: number };
  if (typeof data.emergencyId !== "string" || !Number.isInteger(data.stage) || (data.stage as number) < 0 || (data.stage as number) > 3) throw new Error("Invalid escalation task");
  const ref = db.collection("emergencies").doc(data.emergencyId);
  const stage = data.stage as number;
  if (stage === 3) {
    await db.runTransaction(async tx => {
      const doc = await tx.get(ref);
      if (doc.exists && doc.get("status") === "SEARCHING" && doc.get("dispatchStage") === 2) tx.update(ref, { status: "NO_RESPONDER", updatedAt: FieldValue.serverTimestamp(), completedAt: FieldValue.serverTimestamp() });
    });
    return;
  }
  let shouldDispatch = false;
  await db.runTransaction(async tx => {
    const doc = await tx.get(ref);
    if (!doc.exists || doc.get("status") !== "SEARCHING") return;
    const currentStage = doc.get("dispatchStage");
    if (currentStage === stage) { shouldDispatch = true; return; }
    if (currentStage === stage - 1) { tx.update(ref, { dispatchStage: stage, updatedAt: FieldValue.serverTimestamp() }); shouldDispatch = true; }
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
    const batch = db.batch();
    page.docs.forEach(doc => batch.delete(doc.ref));
    await batch.commit();
    if (page.size < 400) break;
    cursor = page.docs.at(-1);
  }
});
