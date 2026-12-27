import { FieldValue, type DocumentSnapshot, type Firestore, type Timestamp, type Transaction } from "firebase-admin/firestore";

export function openInvitation(attempt: DocumentSnapshot): boolean {
  const expiresAt = attempt.get("expiresAt") as Timestamp | undefined;
  return attempt.get("status") === "INVITED" && (expiresAt === undefined || expiresAt.toMillis() > Date.now());
}

export async function hasActiveAssignment(tx: Transaction, doctor: DocumentSnapshot): Promise<boolean> {
  if (doctor.get("activeEmergencyId")) return true;
  // Existing assignments created before the doctor lock was introduced still count.
  const active = await tx.get(doctor.ref.firestore.collection("emergencies")
    .where("assignedDoctorId", "==", doctor.id)
    .where("status", "in", ["ACCEPTED", "EN_ROUTE", "ARRIVED"]).limit(1));
  return !active.empty;
}

export async function claimEmergency(db: Firestore, doctorId: string, emergencyId: string, transaction?: Transaction): Promise<boolean> {
  const emergencyRef = db.collection("emergencies").doc(emergencyId);
  const doctorRef = db.collection("doctors").doc(doctorId);
  const attemptRef = db.collection("dispatchAttempts").doc(`${emergencyId}_${doctorId}`);
  const claim = async (tx: Transaction) => {
    const [emergency, doctor, attempt] = await tx.getAll(emergencyRef, doctorRef, attemptRef);
    if (emergency.get("status") !== "SEARCHING" || doctor.get("verificationStatus") !== "VERIFIED" ||
        doctor.get("available") !== true || !openInvitation(attempt) || await hasActiveAssignment(tx, doctor)) return false;
    tx.update(emergencyRef, { status: "ACCEPTED", assignedDoctorId: doctorId, acceptedAt: FieldValue.serverTimestamp(), updatedAt: FieldValue.serverTimestamp() });
    tx.update(attemptRef, { status: "ACCEPTED", respondedAt: FieldValue.serverTimestamp() });
    tx.update(doctorRef, { available: false, activeEmergencyId: emergencyId, updatedAt: FieldValue.serverTimestamp() });
    return true;
  };
  return transaction ? claim(transaction) : db.runTransaction(claim);
}
