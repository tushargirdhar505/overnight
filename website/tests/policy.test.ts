import { describe, expect, it } from "vitest";
import { decide, defaultSettings, reasonText, type PolicyInput } from "@/lib/policy";

// Mirrors Sources/OvernightCore/Policy.swift, so the site's demo behaves like the app.
const base: PolicyInput = {
  battery: { percent: 80, onBattery: false },
  thermal: "nominal",
  activeSessions: 1,
  offlineMinutes: 0,
  lidClosed: true,
  paused: false,
  settings: defaultSettings,
};

describe("keep-awake rules (same as the app)", () => {
  it("stays awake while an agent works, lid closed, on a charger", () => {
    expect(decide(base)).toEqual({ awake: true });
  });

  it("sleeps when no agent is working", () => {
    expect(decide({ ...base, activeSessions: 0 })).toEqual({ awake: false, reason: "idle" });
  });

  it("sleeps at or below the battery floor on battery, never below the hard minimum of 5%", () => {
    const onBattery = { ...base, lidClosed: false };
    expect(decide({ ...onBattery, battery: { percent: 10, onBattery: true } })).toEqual({ awake: false, reason: "batteryLow" });
    expect(decide({ ...onBattery, battery: { percent: 11, onBattery: true } })).toEqual({ awake: true });
    expect(decide({ ...onBattery, battery: { percent: 10, onBattery: false } })).toEqual({ awake: true });
    const lowFloor = { ...defaultSettings, batteryFloor: 1 };
    expect(decide({ ...onBattery, settings: lowFloor, battery: { percent: 5, onBattery: true } })).toEqual({ awake: false, reason: "batteryLow" });
  });

  it("sleeps when serious or critical heat, not when fair", () => {
    expect(decide({ ...base, thermal: "fair" })).toEqual({ awake: true });
    expect(decide({ ...base, thermal: "serious" })).toEqual({ awake: false, reason: "tooHot" });
    expect(decide({ ...base, thermal: "critical" })).toEqual({ awake: false, reason: "tooHot" });
  });

  it("sleeps after the offline grace (5 min by default)", () => {
    expect(decide({ ...base, offlineMinutes: 4 })).toEqual({ awake: true });
    expect(decide({ ...base, offlineMinutes: 5 })).toEqual({ awake: false, reason: "offline" });
  });

  it("lid closed on battery: off unless allowed", () => {
    const bag = { ...base, battery: { percent: 70, onBattery: true } };
    expect(decide(bag)).toEqual({ awake: false, reason: "lidClosedOnBattery" });
    expect(decide({ ...bag, settings: { ...defaultSettings, allowLidClosedOnBattery: true } })).toEqual({ awake: true });
    expect(decide({ ...bag, lidClosed: false })).toEqual({ awake: true });
  });

  it("desktop Macs (no battery) are fine with the lid rule", () => {
    expect(decide({ ...base, battery: null })).toEqual({ awake: true });
  });

  it("checks safety first, in the app's order", () => {
    const everything: PolicyInput = { ...base, paused: true, battery: { percent: 3, onBattery: true }, thermal: "critical", activeSessions: 0, offlineMinutes: 60 };
    expect(decide(everything)).toEqual({ awake: false, reason: "paused" });
    expect(decide({ ...everything, paused: false })).toEqual({ awake: false, reason: "batteryLow" });
    expect(decide({ ...everything, paused: false, battery: null })).toEqual({ awake: false, reason: "tooHot" });
    expect(decide({ ...everything, paused: false, battery: null, thermal: "nominal" })).toEqual({ awake: false, reason: "idle" });
  });

  it("every reason has a plain explanation", () => {
    for (const r of ["batteryLow", "tooHot", "idle", "offline", "lidClosedOnBattery", "paused"] as const) {
      expect(reasonText(r).length).toBeGreaterThan(10);
    }
  });
});
