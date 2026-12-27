import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { afterAll, beforeAll, beforeEach, describe, it } from "vitest";
import { assertFails, assertSucceeds, initializeTestEnvironment, type RulesTestEnvironment } from "@firebase/rules-unit-testing";
import { doc, getDoc, setDoc } from "firebase/firestore";

let env: RulesTestEnvironment;

beforeAll(async () => {
  env = await initializeTestEnvironment({
    projectId: "demo-safepulse",
    firestore: { rules: readFileSync(resolve(process.cwd(), "../firestore.rules"), "utf8") },
  });
});

beforeEach(async () => {
  await env.withSecurityRulesDisabled(async context => {
    const db = context.firestore();
    await setDoc(doc(db, "users/patient-1"), { role: "patient" });
    await setDoc(doc(db, "users/doctor-1"), { role: "doctor" });
    await setDoc(doc(db, "users/doctor-2"), { role: "doctor" });
    await setDoc(doc(db, "doctors/doctor-1"), { verificationStatus: "VERIFIED" });
    await setDoc(doc(db, "emergencies/active"), { patientId: "patient-1", assignedDoctorId: "doctor-1", status: "EN_ROUTE", patientLocation: { latitude: 1, longitude: 2 } });
    await setDoc(doc(db, "emergencies/finished"), { patientId: "patient-1", assignedDoctorId: "doctor-1", status: "COMPLETED", patientLocation: { latitude: 1, longitude: 2 } });
  });
});

afterAll(async () => env.cleanup());

describe("emergency Firestore access", () => {
  it("lets the owner and currently assigned doctor read an active emergency", async () => {
    await assertSucceeds(getDoc(doc(env.authenticatedContext("patient-1").firestore(), "emergencies/active")));
    await assertSucceeds(getDoc(doc(env.authenticatedContext("doctor-1").firestore(), "emergencies/active")));
  });

  it("denies unrelated users and assigned doctors after the emergency ends", async () => {
    await assertFails(getDoc(doc(env.authenticatedContext("doctor-2").firestore(), "emergencies/active")));
    await assertFails(getDoc(doc(env.authenticatedContext("doctor-1").firestore(), "emergencies/finished")));
    await assertFails(getDoc(doc(env.unauthenticatedContext().firestore(), "emergencies/active")));
  });

  it("denies client writes even for the patient owner", async () => {
    await assertFails(setDoc(doc(env.authenticatedContext("patient-1").firestore(), "emergencies/active"), { status: "COMPLETED" }));
  });
});
