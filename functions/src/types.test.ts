import { describe, expect, it } from "vitest";
import { canTransition, validLocation } from "./types.js";

describe("emergency state machine", () => {
  it("allows only documented forward and cancellation transitions", () => {
    expect(canTransition("SEARCHING", "ACCEPTED")).toBe(true);
    expect(canTransition("ARRIVED", "COMPLETED")).toBe(true);
    expect(canTransition("ACCEPTED", "SEARCHING")).toBe(false);
    expect(canTransition("COMPLETED", "CANCELLED")).toBe(false);
  });
});

describe("location validation", () => {
  it("accepts bounded coordinates and optional accuracy", () => {
    expect(validLocation({ latitude: 12.97, longitude: 77.59, accuracyM: 20 })).toBe(true);
    expect(validLocation({ latitude: 91, longitude: 77.59 })).toBe(false);
    expect(validLocation({ latitude: 12, longitude: 77, accuracyM: -1 })).toBe(false);
  });
});
