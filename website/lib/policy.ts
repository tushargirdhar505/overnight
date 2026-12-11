// The keep-awake rules, ported from Sources/OvernightCore/Policy.swift so the site's
// demo behaves exactly like the app. Safety checks come first, in the same order.

export type Thermal = "nominal" | "fair" | "serious" | "critical";
export type SleepReason = "batteryLow" | "tooHot" | "idle" | "offline" | "lidClosedOnBattery" | "paused";
export type Decision = { awake: true } | { awake: false; reason: SleepReason };

export const HARD_MINIMUM_BATTERY_FLOOR = 5;

export interface PolicySettings {
  batteryFloor: number;
  allowLidClosedOnBattery: boolean;
  offlineGraceMinutes: number;
}

export const defaultSettings: PolicySettings = {
  batteryFloor: 10,
  allowLidClosedOnBattery: false,
  offlineGraceMinutes: 5,
};

export interface PolicyInput {
  /** null = a desktop Mac. */
  battery: { percent: number; onBattery: boolean } | null;
  thermal: Thermal;
  activeSessions: number;
  offlineMinutes: number;
  lidClosed: boolean;
  paused: boolean;
  settings: PolicySettings;
}

const hot: Thermal[] = ["serious", "critical"];

export function decide(input: PolicyInput): Decision {
  const s = input.settings;
  const floor = Math.max(s.batteryFloor, HARD_MINIMUM_BATTERY_FLOOR);
  if (input.paused) return { awake: false, reason: "paused" };
  if (input.battery?.onBattery && input.battery.percent <= floor) return { awake: false, reason: "batteryLow" };
  if (hot.includes(input.thermal)) return { awake: false, reason: "tooHot" };
  if (input.activeSessions <= 0) return { awake: false, reason: "idle" };
  if (input.offlineMinutes >= s.offlineGraceMinutes) return { awake: false, reason: "offline" };
  if (input.lidClosed && input.battery?.onBattery && !s.allowLidClosedOnBattery) {
    return { awake: false, reason: "lidClosedOnBattery" };
  }
  return { awake: true };
}

export function reasonText(reason: SleepReason): string {
  switch (reason) {
    case "batteryLow": return "Battery is at the floor you set, so the Mac may sleep.";
    case "tooHot": return "The Mac is running hot, so it's allowed to sleep. Always.";
    case "idle": return "No agent is working, so normal sleep comes back.";
    case "offline": return "Offline for too long. Agents can't work anyway, so it sleeps.";
    case "lidClosedOnBattery": return "Lid closed on battery is off until you turn it on in Settings.";
    case "paused": return "You paused Overnight from the menu, so it behaves like a normal Mac.";
  }
}
