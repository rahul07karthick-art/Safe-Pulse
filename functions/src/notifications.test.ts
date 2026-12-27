import { describe, expect, it } from "vitest";
import { notificationId, patientStatusCopy, safeNotificationData, tokenHash } from "./notifications.js";

describe("SafePulse notification payloads", () => {
  it("hashes opaque device identifiers instead of using them as document identifiers", () => {
    const token = "demo-device-token-with-enough-length-to-validate-1234567890";
    expect(tokenHash(token)).toMatch(/^[a-f0-9]{64}$/);
    expect(tokenHash(token)).not.toBe(token);
    expect(tokenHash(token)).toBe(tokenHash(token));
  });

  it("uses stable opaque identifiers for duplicate delivery replacement", () => {
    expect(notificationId("opaque-emergency", "ACCEPTED")).toBe(notificationId("opaque-emergency", "ACCEPTED"));
    expect(notificationId("opaque-emergency", "ACCEPTED")).not.toBe(notificationId("opaque-emergency", "EN_ROUTE"));
  });

  it("keeps invitations to an opaque emergency ID and small routing fields", () => {
    const payload = safeNotificationData({ type: "invitation", emergencyId: "opaque-emergency" });
    expect(payload).toEqual({
      type: "invitation",
      emergencyId: "opaque-emergency",
      notificationId: expect.any(String),
    });
    expect(JSON.stringify(payload)).not.toMatch(/latitude|longitude|medical|category|distance/i);
  });

  it("sends patient updates for the required lifecycle states only", () => {
    expect(patientStatusCopy("ACCEPTED")).toBe("A responder accepted the request.");
    expect(patientStatusCopy("EN_ROUTE")).toBe("The responder is travelling.");
    expect(patientStatusCopy("ARRIVED")).toBe("The responder has arrived.");
    expect(patientStatusCopy("COMPLETED")).toBe("The request is complete.");
    expect(patientStatusCopy("SEARCHING")).toBeUndefined();
    expect(patientStatusCopy("CANCELLED")).toBeUndefined();
    const payload = safeNotificationData({ type: "patient_update", emergencyId: "opaque-emergency", status: "EN_ROUTE" });
    expect(payload).toEqual({
      type: "patient_update",
      emergencyId: "opaque-emergency",
      notificationId: expect.any(String),
      status: "EN_ROUTE",
    });
    expect(JSON.stringify(payload)).not.toMatch(/latitude|longitude|medical|category|distance/i);
  });
});
