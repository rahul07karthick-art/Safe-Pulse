import { randomUUID } from "node:crypto";
import { getFirestore, Timestamp } from "firebase-admin/firestore";
import { geohashForLocation } from "geofire-common";
import { expect, it, vi } from "vitest";
import { acceptEmergency, cancelEmergency, createEmergency, escalateEmergency, getEmergency, listEmergencyInvitations, registerDeviceToken, removeDeviceToken, setDoctorAvailability, verifyDoctor } from "../src/index.js";
import { tokenHash } from "../src/notifications.js";

const enqueue = vi.hoisted(() => vi.fn());
vi.mock("firebase-admin/functions", () => ({ getFunctions: () => ({ taskQueue: () => ({ enqueue }) }) }));
const db = getFirestore();
const location = { latitude: 14, longitude: 78 };
const request = (uid: string, data: unknown, requestId = randomUUID()) =>
  ({ auth: { uid }, data: { requestId, data } }) as Parameters<typeof createEmergency.run>[0];
const task = (emergencyId: string, stage: number) =>
  escalateEmergency.run({ data: { emergencyId, stage } } as Parameters<typeof escalateEmergency.run>[0]);

async function user(role: string) {
  const uid = randomUUID();
  await db.doc(`users/${uid}`).set({ role });
  return uid;
}

it("keeps device token ownership tied to the latest authenticated account", async () => {
  const firstUid = await user("patient");
  const secondUid = await user("doctor");
  const token = "demo-fcm-token-for-emulator-only-with-more-than-20-characters";
  const digest = tokenHash(token);
  await registerDeviceToken.run(request(firstUid, { token, platform: "android" }));
  expect((await db.doc(`deviceTokens/${firstUid}/tokens/${digest}`).get()).get("ownerUid")).toBe(firstUid);
  expect((await db.doc(`deviceTokenOwners/${digest}`).get()).get("ownerUid")).toBe(firstUid);

  await registerDeviceToken.run(request(secondUid, { token, platform: "android" }));
  expect((await db.doc(`deviceTokens/${firstUid}/tokens/${digest}`).get()).exists).toBe(false);
  expect((await db.doc(`deviceTokens/${secondUid}/tokens/${digest}`).get()).get("ownerUid")).toBe(secondUid);
  expect((await db.doc(`deviceTokenOwners/${digest}`).get()).get("ownerUid")).toBe(secondUid);

  await removeDeviceToken.run(request(firstUid, { token }));
  expect((await db.doc(`deviceTokens/${secondUid}/tokens/${digest}`).get()).exists).toBe(true);
  await removeDeviceToken.run(request(secondUid, { token }));
  expect((await db.doc(`deviceTokens/${secondUid}/tokens/${digest}`).get()).exists).toBe(false);
  expect((await db.doc(`deviceTokenOwners/${digest}`).get()).exists).toBe(false);
});

it("commits one SOS for concurrent duplicates and rejects a changed payload", async () => {
  const uid = await user("patient");
  const req = request(uid, { category: "OTHER", location });
  const results = await Promise.all([createEmergency.run(req), createEmergency.run(req)]);
  expect(results[0]).toEqual(results[1]);
  expect((await db.collection("emergencies").where("patientId", "==", uid).get()).size).toBe(1);
  await expect(createEmergency.run(request(uid, { category: "CARDIAC", location }, req.data.requestId)))
    .rejects.toMatchObject({ details: { error: { code: "IDEMPOTENCY_CONFLICT" } } });
});

it("expands through all rings, excludes stale GPS and deduplicates after queue failures", async () => {
  const emergency = db.collection("emergencies").doc();
  await emergency.set({ status: "SEARCHING", dispatchStage: 0, patientLocation: location, category: "OTHER" });
  const doctors = [];
  for (const [offset, age] of [[0.004, 0], [0.014, 0], [0.023, 0], [0.003, 125000]]) {
    const uid = await user("doctor");
    const point = { ...location, latitude: location.latitude + offset };
    await db.doc(`doctors/${uid}`).set({ available: true, verificationStatus: "VERIFIED" });
    await db.doc(`doctorLocations/${uid}`).set({
      location: point, geohash: geohashForLocation([point.latitude, point.longitude]),
      observedAt: Timestamp.fromMillis(Date.now() - age),
    });
    doctors.push(uid);
  }
  const attempts = async () => (await db.collection("dispatchAttempts").where("emergencyId", "==", emergency.id).get())
    .docs.filter(doc => doc.get("doctorId"));
  enqueue.mockReset().mockResolvedValue(undefined);
  await task(emergency.id, 2);
  expect(await attempts()).toHaveLength(0);
  enqueue.mockRejectedValueOnce(new Error("queue unavailable"));
  await expect(task(emergency.id, 0)).rejects.toThrow("queue unavailable");
  await task(emergency.id, 0);
  expect((await attempts()).map(doc => doc.get("doctorId"))).toEqual([doctors[0]]);
  expect(enqueue.mock.calls[0][1]).toMatchObject({ id: expect.any(String), scheduleDelaySeconds: 20 });
  expect(enqueue.mock.calls[0][1]).toEqual(enqueue.mock.calls[1][1]);
  const list = await listEmergencyInvitations.run(request(doctors[0], {}));
  expect(list.data.invitations).toEqual([
    expect.objectContaining({ emergencyId: emergency.id, category: "OTHER", distanceM: expect.any(Number), expiresAt: expect.any(String) }),
  ]);
  expect(list.data.invitations[0]).not.toHaveProperty("patientLocation");
  enqueue.mockRejectedValueOnce({ code: "functions/task-already-exists" });
  await task(emergency.id, 0);
  await task(emergency.id, 1);
  expect(await attempts()).toHaveLength(2);
  await task(emergency.id, 2);
  await task(emergency.id, 0);
  expect((await attempts()).map(doc => doc.get("doctorId"))).toEqual(expect.arrayContaining(doctors.slice(0, 3)));
  expect(await attempts()).toHaveLength(3);
  await task(emergency.id, 3);
  const terminal = (await emergency.get()).data();
  expect(terminal?.status).toBe("NO_RESPONDER");
  await task(emergency.id, 3);
  expect((await emergency.get()).data()).toEqual(terminal);
  expect(terminal).not.toHaveProperty("patientLocation");
  expect((await listEmergencyInvitations.run(request(doctors[0], {}))).data.invitations).toEqual([]);
}, 15000);

it("stops pending tasks after cancellation and does not replay a stale read", async () => {
  const uid = await user("patient");
  const emergency = db.collection("emergencies").doc();
  await emergency.set({ patientId: uid, status: "SEARCHING", dispatchStage: 0, patientLocation: location });
  const req = request(uid, { emergencyId: emergency.id });
  await getEmergency.run(req);
  await cancelEmergency.run(req);
  enqueue.mockClear();
  await task(emergency.id, 0);
  await task(emergency.id, 1);
  expect(enqueue).not.toHaveBeenCalled();
  const view = await getEmergency.run(req);
  expect(view.data).toMatchObject({ status: "CANCELLED" });
  expect(view.data).not.toHaveProperty("patientLocation");
});

it("rejects expired invites and keeps assigned doctors unavailable", async () => {
  const uid = await user("doctor");
  await db.doc(`doctors/${uid}`).set({ available: true, verificationStatus: "VERIFIED" });
  const emergency = db.collection("emergencies").doc();
  await emergency.set({ status: "SEARCHING", dispatchStage: 2 });
  await db.doc(`dispatchAttempts/${emergency.id}_${uid}`).set({
    status: "INVITED", expiresAt: Timestamp.fromMillis(Date.now() - 1000),
  });
  await expect(acceptEmergency.run(request(uid, { emergencyId: emergency.id }))).rejects.toMatchObject({
    code: "failed-precondition",
  });
  await db.doc(`doctors/${uid}`).update({ activeEmergencyId: emergency.id, available: false });
  await expect(setDoctorAvailability.run(request(uid, { available: true }))).rejects.toMatchObject({
    code: "failed-precondition",
  });
});


it("allows only an admin to verify and audits the decision once", async () => {
  const doctor = await user("doctor");
  const admin = await user("admin");
  await db.doc(`doctors/${doctor}`).set({ verificationStatus: "PENDING" });
  const payload = { doctorId: doctor, decision: "VERIFIED" };
  await expect(verifyDoctor.run(request(doctor, payload))).rejects.toMatchObject({ code: "permission-denied" });
  const req = request(admin, payload);
  expect(await verifyDoctor.run(req)).toEqual(await verifyDoctor.run(req));
  expect((await db.collection("auditLogs").where("targetId", "==", doctor).get()).size).toBe(1);
});
