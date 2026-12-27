export const EMERGENCY_STATUSES = ["SEARCHING", "ACCEPTED", "EN_ROUTE", "ARRIVED", "COMPLETED", "CANCELLED", "NO_RESPONDER"] as const;
export type EmergencyStatus = (typeof EMERGENCY_STATUSES)[number];
export const CATEGORIES = ["CARDIAC", "CHEST_PAIN", "STROKE", "ALLERGIC_REACTION", "ROAD_ACCIDENT", "BREATHING", "OTHER"] as const;
export type EmergencyCategory = (typeof CATEGORIES)[number];
export type Role = "patient" | "doctor" | "admin";

export interface LocationInput { latitude: number; longitude: number; accuracyM?: number }
export interface RequestEnvelope<T> { requestId: string; data: T }
export interface Success<T> { ok: true; data: T; serverTime: string }
export interface Failure { ok: false; error: { code: string; message: string; retryable: boolean } }
export type ApiEnvelope<T> = Success<T> | Failure;
export interface NotificationAdapter {
  sendDoctorInvitation(input: { doctorId: string; emergencyId: string; category: EmergencyCategory; distanceM: number; expiresAt: string }): Promise<void>;
  sendPatientUpdate(input: { patientId: string; emergencyId: string; status: EmergencyStatus }): Promise<void>;
}

export const TRANSITIONS: Readonly<Record<EmergencyStatus, readonly EmergencyStatus[]>> = {
  SEARCHING: ["ACCEPTED", "CANCELLED", "NO_RESPONDER"],
  ACCEPTED: ["EN_ROUTE", "CANCELLED"],
  EN_ROUTE: ["ARRIVED", "CANCELLED"],
  ARRIVED: ["COMPLETED", "CANCELLED"],
  COMPLETED: [], CANCELLED: [], NO_RESPONDER: [],
};

export function validLocation(value: unknown): value is LocationInput {
  if (!value || typeof value !== "object") return false;
  const p = value as Record<string, unknown>;
  return typeof p.latitude === "number" && Number.isFinite(p.latitude) && p.latitude >= -90 && p.latitude <= 90
    && typeof p.longitude === "number" && Number.isFinite(p.longitude) && p.longitude >= -180 && p.longitude <= 180
    && (p.accuracyM === undefined || (typeof p.accuracyM === "number" && Number.isFinite(p.accuracyM) && p.accuracyM >= 0 && p.accuracyM <= 10000));
}

export function canTransition(from: EmergencyStatus, to: EmergencyStatus): boolean {
  return TRANSITIONS[from].includes(to);
}
