import { createHash } from "node:crypto";
import { getMessaging, type MulticastMessage } from "firebase-admin/messaging";
import type { Firestore, QueryDocumentSnapshot } from "firebase-admin/firestore";
import { logger } from "firebase-functions";
import type { EmergencyCategory, EmergencyStatus, NotificationAdapter } from "./types.js";

const CHANNEL_ID = "safepulse_emergency";
const invitationTtlMs = (expiresAt: string) => {
  const expiry = Date.parse(expiresAt);
  return Number.isFinite(expiry) ? Math.max(0, Math.min(expiry - Date.now(), 28 * 24 * 60 * 60 * 1000)) : 0;
};

export function tokenHash(token: string): string {
  return createHash("sha256").update(token).digest("hex");
}

export function notificationId(emergencyId: string, status: EmergencyStatus): string {
  return createHash("sha256").update(`${emergencyId}:${status}`).digest("hex").slice(0, 32);
}

export function safeNotificationData(input: { emergencyId: string; status?: EmergencyStatus; type: "invitation" | "patient_update" }) {
  return {
    type: input.type,
    emergencyId: input.emergencyId,
    notificationId: notificationId(input.emergencyId, input.status ?? "SEARCHING"),
    ...(input.status ? { status: input.status } : {}),
  };
}

export function patientStatusCopy(status: EmergencyStatus): string | undefined {
  switch (status) {
    case "ACCEPTED": return "A responder accepted the request.";
    case "EN_ROUTE": return "The responder is travelling.";
    case "ARRIVED": return "The responder has arrived.";
    case "COMPLETED": return "The request is complete.";
    default: return undefined;
  }
}

export class SimulatedNotificationAdapter implements NotificationAdapter {
  async sendDoctorInvitation(input: { doctorId: string; emergencyId: string; category: EmergencyCategory; distanceM: number; expiresAt: string }): Promise<void> {
    logger.info("simulated_notification", {
      kind: "invitation",
      recipientHash: tokenHash(input.doctorId).slice(0, 12),
      emergencyId: input.emergencyId,
    });
  }

  async sendPatientUpdate(input: { patientId: string; emergencyId: string; status: EmergencyStatus }): Promise<void> {
    if (!patientStatusCopy(input.status)) return;
    logger.info("simulated_notification", {
      kind: "patient_update",
      recipientHash: tokenHash(input.patientId).slice(0, 12),
      emergencyId: input.emergencyId,
      status: input.status,
    });
  }
}

export class FcmNotificationAdapter implements NotificationAdapter {
  constructor(private readonly db: Firestore) {}

  async sendDoctorInvitation(input: { doctorId: string; emergencyId: string; category: EmergencyCategory; distanceM: number; expiresAt: string }): Promise<void> {
    await this.sendToUser(input.doctorId, {
      type: "invitation",
      emergencyId: input.emergencyId,
      title: "SafePulse",
      body: "A new request needs review.",
      data: safeNotificationData({ type: "invitation", emergencyId: input.emergencyId }),
      ttlMs: invitationTtlMs(input.expiresAt),
    });
  }

  async sendPatientUpdate(input: { patientId: string; emergencyId: string; status: EmergencyStatus }): Promise<void> {
    const body = patientStatusCopy(input.status);
    if (!body) return;
    await this.sendToUser(input.patientId, {
      type: "patient_update",
      emergencyId: input.emergencyId,
      title: "SafePulse update",
      body,
      data: safeNotificationData({ type: "patient_update", emergencyId: input.emergencyId, status: input.status }),
      ttlMs: 5 * 60 * 1000,
    });
  }

  private async sendToUser(uid: string, message: { type: string; emergencyId: string; title: string; body: string; data: Record<string, string>; ttlMs: number }): Promise<void> {
    const snapshot = await this.db.collection(`deviceTokens/${uid}/tokens`).get();
    if (snapshot.empty) return;
    const docs = snapshot.docs.filter(doc => typeof doc.get("token") === "string" && doc.get("token").length > 0);
    for (let offset = 0; offset < docs.length; offset += 500) {
      const batch = docs.slice(offset, offset + 500);
      const payload: MulticastMessage = {
        tokens: batch.map(doc => doc.get("token") as string),
        notification: { title: message.title, body: message.body },
        data: message.data,
        android: {
          priority: "high",
          ttl: message.ttlMs,
          notification: { channelId: CHANNEL_ID, tag: message.data.notificationId },
        },
      };
      const result = await getMessaging().sendEachForMulticast(payload);
      const cleanup = batch.flatMap((doc, index) => {
        const error = result.responses[index]?.error;
        if (error?.code === "messaging/registration-token-not-registered" || error?.code === "messaging/invalid-registration-token") {
          return [this.removeInvalidToken(doc, uid)];
        }
        return [];
      });
      await Promise.all(cleanup);
      if (result.failureCount > cleanup.length) logger.warn("notification_delivery_partial_failure", { kind: message.type, emergencyId: message.emergencyId, failedCount: result.failureCount - cleanup.length });
    }
  }

  private async removeInvalidToken(doc: QueryDocumentSnapshot, uid: string): Promise<void> {
    const digest = doc.get("tokenHash") as string | undefined;
    if (!digest) return;
    const ownerRef = this.db.doc(`deviceTokenOwners/${digest}`);
    await this.db.runTransaction(async tx => {
      const owner = await tx.get(ownerRef);
      if (owner.get("ownerUid") !== uid) return;
      tx.delete(doc.ref);
      tx.delete(ownerRef);
    });
  }
}

export function createNotificationAdapter(db: Firestore): NotificationAdapter {
  const mode = process.env.NOTIFICATION_ADAPTER;
  if (mode === "simulated" || (process.env.FUNCTIONS_EMULATOR === "true" && mode !== "fcm")) return new SimulatedNotificationAdapter();
  if (mode === "fcm") return new FcmNotificationAdapter(db);
  return {
    async sendDoctorInvitation() {},
    async sendPatientUpdate() {},
  };
}
