import { randomUUID } from "node:crypto";
import { initializeApp } from "firebase-admin/app";
import { FieldValue, getFirestore } from "firebase-admin/firestore";
import { describe, expect, it } from "vitest";
import { claimEmergency } from "../src/dispatch.js";

const db = getFirestore(initializeApp({ projectId: "demo-safepulse" }, "dispatch-emulator-test"));

describe("emergency acceptance transaction", () => {
  it("allows exactly one invited doctor to win concurrent acceptance", async () => {
    const emergencyId = randomUUID();
    const doctorIds = [randomUUID(), randomUUID()];
    await db.collection("emergencies").doc(emergencyId).set({ status: "SEARCHING", dispatchStage: 0, patientId: randomUUID() });
    for (const doctorId of doctorIds) {
      await db.collection("doctors").doc(doctorId).set({ verificationStatus: "VERIFIED", available: true });
      await db.collection("dispatchAttempts").doc(`${emergencyId}_${doctorId}`).set({ emergencyId, doctorId, status: "INVITED", createdAt: FieldValue.serverTimestamp() });
    }

    const seeded = await Promise.all(doctorIds.map(async doctorId => ({
      doctor: await db.collection("doctors").doc(doctorId).get(),
      attempt: await db.collection("dispatchAttempts").doc(`${emergencyId}_${doctorId}`).get(),
    })));
    expect((await db.collection("emergencies").doc(emergencyId).get()).exists).toBe(true);
    expect(seeded.every(row => row.doctor.get("verificationStatus") === "VERIFIED" && row.doctor.get("available") === true && row.attempt.get("status") === "INVITED")).toBe(true);

    const winners = await Promise.all(doctorIds.map(doctorId => claimEmergency(db, doctorId, emergencyId)));
    const emergency = await db.collection("emergencies").doc(emergencyId).get();
    expect(winners.filter(Boolean)).toHaveLength(1);
    expect(doctorIds).toContain(emergency.get("assignedDoctorId"));
    expect(emergency.get("status")).toBe("ACCEPTED");
  });
});
