// "Both devices" (upload contract v1), through the real listeners: the /healthz flag the phone
// waits for, and the Watch whole night and heart-rate bands going in through /health/ingest and out
// through /reader/card, kept key by key when an older phone uploads the same day.
import { afterEach, describe, expect, it } from "vitest";
import { hrBandKeys } from "@navaigate/navfit-core/health-data";
import { makeService, tokens } from "./helpers";

let made: Array<ReturnType<typeof makeService>> = [];
const make = () => { const m = makeService(); made.push(m); return m; };
afterEach(() => { for (const m of made) { m.service.stopTimers(); m.cleanup(); } made = []; });

const old = (day: string, watchSteps = 1000) => ({
  day, watchSteps, watchSleepSeconds: 15_576, watchHrv: 48.6, watchRestingHeartRate: 67, vo2Max: null,
  heartRateRecovery: null, weightKg: null, bodyFatPercent: null, leanMassKg: null, workoutMinutes: 40, workoutCount: 2,
});
const night = {
  watchNightStart: "2026-11-30T22:36:00+01:00", watchNightEnd: "2026-12-01T06:51:00+01:00",
  watchAsleepSeconds: 26_100, watchDeepSeconds: null, watchRemSeconds: null, watchCoreSeconds: null, watchAwakeSeconds: 2_700,
  watchNightHrv: 41.2, watchSleepingHeartRate: 64.5, watchLowestHeartRate: 55, watchBreathing: 15.4, watchWristTemperature: 35.62, watchOxygen: 96.5,
};
const bands = { ...Object.fromEntries(hrBandKeys.map((key) => [key, 0])), hrBand80: 312.5, hrBand130: 12, hrCoveredMinutes: 980.4 };

describe("both devices: ingest", () => {
  it("/healthz says which new upload fields are stored, on both listeners", async () => {
    const m = make();
    expect((await (await m.pub("/healthz")).json()).ingest).toEqual({ watchNight: 1, hrBands: 1 });
    expect((await (await m.lan("/healthz")).json()).ingest).toEqual({ watchNight: 1, hrBands: 1 });
  });

  it("stores a new upload's fields, keeps them through an old phone's upload, and the card carries them", async () => {
    const m = make();
    const ingest = (days: unknown[]) => m.phone("/health/ingest", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ days }) });
    expect((await ingest([old("2026-11-30"), { ...old("2026-12-01"), ...night, ...bands }])).status).toBe(200);
    expect((await ingest([old("2026-12-01", 2500)])).status).toBe(200);
    const card = await (await m.lan("/reader/card", { headers: { authorization: `Bearer ${tokens.reader}` } })).json();
    const day = card.apple.days.find((row: { day: string }) => row.day === "2026-12-01");
    expect(day.watchSteps).toBe(2500);
    for (const [key, value] of Object.entries({ ...night, ...bands })) if (value !== null) expect(day[key], key).toEqual(value);
    // The old day is stored exactly as before.
    expect(card.apple.days.find((row: { day: string }) => row.day === "2026-11-30")).toEqual(old("2026-11-30"));
  });
});
