import { FieldValue, type Firestore } from "firebase-admin/firestore";

export async function claimEmergency(db: Firestore, doctorId: string, emergencyId: string): Promise<boolean> {
  const emergencyRef = db.collection("emergencies").doc(emergencyId);
  const doctorRef = db.collection("doctors").doc(doctorId);
  const attemptRef = db.collection("dispatchAttempts").doc(`${emergencyId}_${doctorId}`);
  return db.runTransaction(async tx => {
    const [emergency, doctor, attempt] = await Promise.all([tx.get(emergencyRef), tx.get(doctorRef), tx.get(attemptRef)]);
    const eligible = emergency.exists && doctor.exists && emergency.get("status") === "SEARCHING" && doctor.get("verificationStatus") === "VERIFIED" && doctor.get("available") === true && attempt.exists && attempt.get("status") === "INVITED";
    if (!eligible) return false;
    tx.update(emergencyRef, { status: "ACCEPTED", assignedDoctorId: doctorId, acceptedAt: FieldValue.serverTimestamp(), updatedAt: FieldValue.serverTimestamp() });
    tx.update(attemptRef, { status: "ACCEPTED", respondedAt: FieldValue.serverTimestamp() });
    tx.update(doctorRef, { available: false, updatedAt: FieldValue.serverTimestamp() });
    return true;
  });
}
