// Oura start-order safety. A server started on a copy of the data with Oura off could have its first
// /health/days rewrite recovery-audit.json smaller: every day's record laid over again from the Watch
// alone, with fewer inputs. With Oura off, or on without a snapshot yet, the service may serve less but
// must leave every store as it is.
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { afterEach, describe, expect, it } from "vitest";
import { makeService } from "./helpers";
import type { OuraSource } from "../src/service";
import { writeAudit } from "../src/recovery-audit";

let made: Array<ReturnType<typeof makeService>> = [];
const make = (options?: Parameters<typeof makeService>[0]) => { const m = makeService(options); made.push(m); return m; };
afterEach(() => { for (const m of made) { m.service.stopTimers(); m.cleanup(); } made = []; });

const dayKey = (offset: number) => new Date(Date.now() - offset * 86_400_000).toISOString().slice(0, 10);
const span = 60;
// Made-up Oura days with every recovery input, so the audit records carry the ring's signals too.
const ouraDays = Array.from({ length: span }, (_, i) => ({
  day: dayKey(span - 1 - i), sleep: 70 + (i % 9), readiness: 68 + (i % 11), activity: 75, steps: 8000 + i * 13,
  sleepSeconds: 25_000 + (i % 7) * 600, hrv: 40 + (i % 13), restingHeartRate: 52 + (i % 5), stressSeconds: 3600,
  night: { averageHeartRate: 58 + (i % 4), temperatureDeviation: ((i % 5) - 2) / 10, breathing: 14 + (i % 3) / 2 },
}));
const ready: OuraSource = async () => ({ status: "ready", checkedAt: new Date().toISOString(), message: null, days: ouraDays });
const appleDays = Array.from({ length: span }, (_, i) => ({
  day: dayKey(span - 1 - i), watchSteps: 7000 + i * 11, watchSleepSeconds: 24_000 + (i % 6) * 500, watchHrv: 38 + (i % 9),
  watchRestingHeartRate: 54 + (i % 4), vo2Max: null, heartRateRecovery: null, weightKg: 80, bodyFatPercent: null, leanMassKg: null,
  workoutMinutes: i % 3 ? 0 : 30, workoutCount: i % 3 ? 0 : 1,
}));

/** Every file under data/ but the request log, by name, as bytes. */
function files(root: string) {
  const out: Record<string, string> = {};
  const walk = (dir: string) => {
    for (const name of fs.readdirSync(dir)) {
      const full = path.join(dir, name);
      const rel = path.relative(root, full);
      if (rel === "logs" || rel.startsWith("logs" + path.sep)) continue;
      if (fs.statSync(full).isDirectory()) walk(full);
      else out[rel] = fs.readFileSync(full).toString("base64");
    }
  };
  walk(root);
  return out;
}

/** A data folder made by a service with Oura ready: Apple days, a meal, the audit written by /health/days. */
async function seeded() {
  const first = make({ oura: ready });
  const up = await first.phone("/health/ingest", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ days: appleDays }) });
  expect(up.status).toBe(200);
  expect((await first.phone("/health/food", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ op: "add", text: "porridge with banana" }) })).status).toBeLessThan(300);
  expect((await first.phone("/health/days?days=60")).status).toBe(200);
  const audit = path.join(first.data, "recovery-audit.json");
  expect(fs.existsSync(audit)).toBe(true);
  return first;
}

/** Everything a running app does to its stores on its own and on the phone's and the card's reads. */
async function exercise(m: ReturnType<typeof makeService>) {
  for (const url of ["/health/days?days=7", "/health/days?days=365", "/health/now", "/health/food", "/health/workouts"]) expect((await m.phone(url)).status, url).toBe(200);
  expect((await m.lan("/reader/card", { headers: m.auth("reader-made-up-token-0123456789abcdef0123456789abcd") })).status).toBe(200);
  await m.service.parts.food.sweep();
  await m.service.parts.jobs.sweep();
  await m.service.checkSummaryNow();
}

describe("Oura start-order safety", () => {
  const cases: Array<[string, { oura?: OuraSource; env?: Record<string, string> }]> = [
    ["Oura off", {}],
    ["Oura on, not signed in yet", { oura: async () => ({ status: "connect", checkedAt: null, message: "Oura needs to be reconnected.", days: [] }) }],
    ["Oura on, no app keys yet", { oura: async () => ({ status: "setup", checkedAt: null, message: null, days: [] }) }],
    ["Oura on, unreachable on its first check", { oura: async () => ({ status: "unavailable", checkedAt: null, message: "Oura could not refresh.", days: [] }) }],
    ["Oura on, its check throws", { oura: async () => { throw new Error("offline"); } }],
  ];
  for (const [name, options] of cases) {
    it(`${name}: a copy of the data stays byte-identical through every read, sweep and check`, async () => {
      const first = await seeded();
      const copy = fs.mkdtempSync(path.join(os.tmpdir(), "navfit-copy-"));
      fs.cpSync(first.data, path.join(copy, "data"), { recursive: true });
      const before = files(path.join(copy, "data"));
      const audit = Buffer.from(before["recovery-audit.json"]!, "base64").length;
      const second = make({ root: copy, ...options });
      await exercise(second);
      const after = files(path.join(copy, "data"));
      expect(Buffer.from(after["recovery-audit.json"]!, "base64").length).toBe(audit);
      expect(after).toEqual(before);
    });
  }

  it("adds no file to a data folder that had none: a copy without jobs.json stays without it", async () => {
    const first = await seeded();
    const copy = fs.mkdtempSync(path.join(os.tmpdir(), "navfit-copy-"));
    fs.cpSync(first.data, path.join(copy, "data"), { recursive: true });
    fs.rmSync(path.join(copy, "data", "jobs.json"));
    const before = files(path.join(copy, "data"));
    const second = make({ root: copy });
    await exercise(second);
    expect(files(path.join(copy, "data"))).toEqual(before);
  });

  it("still writes the record once Oura is ready", async () => {
    const m = make({ oura: ready });
    await m.phone("/health/ingest", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ days: appleDays }) });
    expect(fs.existsSync(path.join(m.data, "recovery-audit.json"))).toBe(false);
    expect((await m.phone("/health/days?days=7")).status).toBe(200);
    const days = JSON.parse(fs.readFileSync(path.join(m.data, "recovery-audit.json"), "utf8")).days;
    expect(days.length).toBeGreaterThan(30);
  });

  it("never lays a record with fewer inputs over a kept one, even when Oura is ready", async () => {
    const m = make({ oura: ready });
    await m.phone("/health/ingest", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ days: appleDays }) });
    await m.phone("/health/days?days=7");
    const file = path.join(m.data, "recovery-audit.json");
    const kept = fs.readFileSync(file);
    const day = JSON.parse(kept.toString()).days.at(-1);
    // The same day again with only one of its inputs: refused, the file is untouched.
    const fewer = { ...day, present: day.present.slice(0, 1) };
    const result = {
      day: day.day, version: day.version, device: day.device, weightPresent: day.weightPresent, historyNights: day.historyNights,
      D: day.D, centred: day.centred, display: day.display,
      parts: fewer.present.map((signal: string) => ({ signal, ...day.inputs[signal] })),
    };
    expect(writeAudit([result as never], file)).toBe(false);
    expect(fs.readFileSync(file).equals(kept)).toBe(true);
  });
});
