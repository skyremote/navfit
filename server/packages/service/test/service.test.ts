// The service around the phone routes: the two listeners, the tokens, the rate limits, the request log,
// the export, the nightly backup, the timers, the zone header and Oura staying off.
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { gunzipSync } from "node:zlib";
import { afterEach, describe, expect, it, vi } from "vitest";
import { writeFileAtomic } from "../src/atomic";
import { checkEntries, nextBackup } from "../src/backup";
import { takeOuraLock } from "../src/guards";
import { phonePaths } from "../src/service";
import { readTar } from "../src/tar";
import { makeService, tokens } from "./helpers";

let made: Array<ReturnType<typeof makeService>> = [];
const make = (options?: Parameters<typeof makeService>[0]) => { const m = makeService(options); made.push(m); return m; };
afterEach(() => { vi.useRealTimers(); for (const m of made) { m.service.stopTimers(); m.cleanup(); } made = []; });

const day = (d: string, steps: number) => ({ day: d, watchSteps: steps, watchSleepSeconds: null, watchHrv: null, watchRestingHeartRate: null, vo2Max: null, heartRateRecovery: null, weightKg: 80, bodyFatPercent: null, leanMassKg: null, workoutMinutes: 20, workoutCount: 1 });
const upload = (m: ReturnType<typeof makeService>, days = [day("2026-11-28", 5000), day("2026-11-29", 7000)]) =>
  m.phone("/health/ingest", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ days }) });

describe("the two listeners", () => {
  const phoneRoutes = [["POST", "/health/ingest"], ["GET", "/health/now"], ["GET", "/health/days"], ["GET", "/health/food"], ["GET", "/health/workouts"]] as const;

  it("serves the worker and admin routes on the LAN listener only, never on the public one", async () => {
    const m = make();
    for (const [method, url] of phoneRoutes) expect((await m.pub(url, { method })).status, url).toBe(401);
    for (const url of ["/internal/jobs/lease", "/internal/jobs/x/result", "/internal/jobs/x/fail"]) expect((await m.pub(url, { method: "POST", headers: m.auth(tokens.worker) })).status).toBe(404);
    expect((await m.pub("/admin/export", { headers: m.auth(tokens.admin) })).status).toBe(404);
    expect((await m.pub("/healthz")).status).toBe(200);
    expect((await m.lan("/healthz")).status).toBe(200);
    expect((await m.pub("/anything/else")).status).toBe(404);
    expect(phonePaths).toEqual(["/health/ingest", "/health/now", "/health/days", "/health/food", "/health/workouts"]);
  });

  it("serves the five phone routes on the LAN listener too by default, behind the same phone token", async () => {
    // Refusals on their own service: ten failed sign-ins from one address in a minute answer 429.
    const refusing = make();
    for (const [method, url] of phoneRoutes) expect((await refusing.lan(url, { method })).status, url).toBe(401);
    for (const token of [tokens.reader, tokens.worker, tokens.admin]) expect((await refusing.lan("/health/now", { headers: refusing.auth(token) })).status).toBe(401);
    const m = make();
    const lanPhone = (url: string, init: RequestInit = {}) => m.lan(url, { ...init, headers: { ...m.auth(tokens.phone), ...(init.headers as Record<string, string> | undefined) } });
    const days = { days: [day("2026-11-28", 5000), day("2026-11-29", 7000)] };
    expect((await lanPhone("/health/ingest", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(days) })).status).toBe(200);
    for (const url of ["/health/now", "/health/days?days=7", "/health/food", "/health/workouts"]) expect((await lanPhone(url)).status, url).toBe(200);
    // The two listeners share one store: what came in over the LAN is what the public listener gives back.
    const answer = async (r: Response | Promise<Response>) => { const { updatedAt: _, ...rest } = await (await r).json(); return rest; };
    expect(await answer(lanPhone("/health/days?days=7"))).toEqual(await answer(m.phone("/health/days?days=7")));
  });

  it("takes the phone routes off the LAN listener with NAVFIT_LAN_PHONE=off, and leaves the public one as it was", async () => {
    const m = make({ env: { NAVFIT_LAN_PHONE: "off" } });
    expect(m.settings.lanPhone).toBe(false);
    for (const [method, url] of phoneRoutes) {
      expect((await m.lan(url, { method, headers: m.auth(tokens.phone) })).status, url).toBe(404);
      expect((await m.pub(url, { method })).status, url).toBe(401);
    }
    expect((await m.phone("/health/now")).status).toBe(200);
    expect((await m.lan("/healthz")).status).toBe(200);
    expect(make().settings.lanPhone).toBe(true);
  });

  it("answers the five phone routes with the phone token", async () => {
    const m = make();
    expect((await upload(m)).status).toBe(200);
    expect((await m.phone("/health/now")).status).toBe(200);
    expect((await m.phone("/health/days?days=7")).status).toBe(200);
    expect((await m.phone("/health/food")).status).toBe(200);
    expect((await m.phone("/health/workouts")).status).toBe(200);
  });

  it("guards /reader/card with a reader token only, and gives the card's whole answer", async () => {
    const m = make();
    await upload(m);
    expect((await m.pub("/reader/card")).status).toBe(401);
    expect((await m.pub("/reader/card", { headers: m.auth(tokens.phone) })).status).toBe(401);
    expect((await m.lan("/reader/card", { headers: m.auth(tokens.worker) })).status).toBe(401);
    expect((await m.pub("/reader/card?day=nope", { headers: m.auth(tokens.reader) })).status).toBe(400);
    const card = await (await m.lan("/reader/card?day=2026-11-28", { headers: m.auth(tokens.reader) })).json();
    expect(Object.keys(card)).toEqual(["ok", "updatedAt", "today", "day", "oura", "apple", "food", "summaries", "workouts", "agentWrites", "thinking"]);
    expect(card.day).toBe("2026-11-28");
    expect(card.apple.days).toHaveLength(2);
    expect(card.oura.status).toBe("setup");
    expect(card.food.day).toBe("2026-11-28");
  });

  it("refuses the phone token where it does not belong, and the admin token on the phone routes", async () => {
    const m = make();
    expect((await m.lan("/admin/export", { headers: m.auth(tokens.phone) })).status).toBe(401);
    expect((await m.pub("/health/now", { headers: m.auth(tokens.admin) })).status).toBe(401);
  });
});

describe("rate limits and the request log", () => {
  it("allows 120 phone requests a minute per token, then answers 429", async () => {
    const m = make();
    for (let i = 0; i < 120; i++) expect((await m.phone("/health/workouts")).status).toBe(200);
    const over = await m.phone("/health/workouts");
    expect(over.status).toBe(429);
    expect(over.headers.get("retry-after")).toBe("60");
  });

  it("caps failed sign-ins at 10 a minute per address", async () => {
    vi.useFakeTimers({ toFake: ["Date"], now: Date.parse("2026-11-29T10:00:00Z") });
    const m = make({ env: { NAVFIT_BEHIND_CLOUDFLARE: "on" } });
    const from = (ip: string, token = "wrong-token") => m.pub("/health/now", { headers: { authorization: `Bearer ${token}`, "cf-connecting-ip": ip } });
    for (let i = 0; i < 10; i++) expect((await from("203.0.113.7")).status).toBe(401);
    expect((await from("203.0.113.7")).status).toBe(429);
    // A valid token from the locked-out address still passes: a stranger's guesses never lock out the phone.
    expect((await from("203.0.113.7", tokens.phone)).status).toBe(200);
    expect((await from("198.51.100.2", tokens.phone)).status).toBe(200);
    expect((await from("198.51.100.2")).status).toBe(401);
    vi.setSystemTime(Date.now() + 61_000);
    expect((await from("203.0.113.7")).status).toBe(401);
  });

  it("logs time, method, path, status, ms, client and bytes, never a body, a header or a token", async () => {
    const m = make();
    await upload(m);
    await m.pub("/health/now", { headers: { authorization: "Bearer wrong", "cf-ray": "8f00-FRA" } });
    const dir = path.join(m.data, "logs");
    const text = fs.readdirSync(dir).map((f) => fs.readFileSync(path.join(dir, f), "utf8")).join("");
    const lines = text.trim().split("\n").map((l) => JSON.parse(l));
    expect(lines[0]).toMatchObject({ method: "POST", path: "/health/ingest", status: 200, client: "phone", listener: "public" });
    // bytesIn is the declared content-length (curl and the phones send it; this in-process request does not).
    expect(typeof lines[0].bytesIn).toBe("number");
    expect(lines[0].bytesOut).toBe(JSON.stringify({ ok: true, days: 2, received: 2 }).length);
    expect(lines[1]).toMatchObject({ path: "/health/now", status: 401, client: "unknown", cfRay: "8f00-FRA" });
    expect(Object.keys(lines[1]).sort()).toEqual(["bytesIn", "bytesOut", "cfRay", "client", "listener", "method", "ms", "path", "status", "time"]);
    expect(text).not.toContain(tokens.phone);
    expect(text).not.toContain("wrong");
    expect(text).not.toContain("watchSteps");
    expect(fs.statSync(path.join(dir, fs.readdirSync(dir)[0]!)).mode & 0o777).toBe(0o600);
  });
});

describe("the stores' one atomic write", () => {
  it("writes owner-only, through a temporary file, and leaves nothing else behind", () => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), "navfit-atomic-"));
    const file = path.join(dir, "sub", "x.json");
    writeFileAtomic(file, "{}");
    writeFileAtomic(file, '{"a":1}');
    expect(fs.readFileSync(file, "utf8")).toBe('{"a":1}');
    expect(fs.statSync(file).mode & 0o777).toBe(0o600);
    expect(fs.statSync(path.dirname(file)).mode & 0o777).toBe(0o700);
    expect(fs.readdirSync(path.dirname(file))).toEqual(["x.json"]);
    fs.rmSync(dir, { recursive: true, force: true });
  });

  it("every store the service writes is owner-only and in the documented format", async () => {
    const m = make();
    await upload(m);
    await m.phone("/health/food", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ op: "add", text: "toast" }) });
    await m.phone("/health/days");
    for (const name of ["apple-health-summaries.json", "food-log.json", "jobs.json"]) {
      const full = path.join(m.data, name);
      expect(fs.statSync(full).mode & 0o777, name).toBe(0o600);
    }
    const apple = JSON.parse(fs.readFileSync(path.join(m.data, "apple-health-summaries.json"), "utf8"));
    expect(Object.keys(apple)).toEqual(["importedAt", "days"]);
    expect(Object.keys(JSON.parse(fs.readFileSync(path.join(m.data, "food-log.json"), "utf8")))).toEqual(["entries", "settings"]);
  });
});

describe("the export and the nightly backup", () => {
  it("/admin/export gives a tar of the data that the system's tar restores, and a service on the restored copy answers the same", async () => {
    const m = make();
    await upload(m);
    await m.phone("/health/food", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ op: "add", text: "toast" }) });
    expect((await m.lan("/admin/export")).status).toBe(401);
    const got = await m.lan("/admin/export", { headers: m.auth(tokens.admin) });
    expect(got.status).toBe(200);
    expect(got.headers.get("content-type")).toBe("application/x-tar");
    const tar = Buffer.from(await got.arrayBuffer());
    const names = readTar(tar).map((e) => e.name);
    expect(names).toEqual(expect.arrayContaining(["apple-health-summaries.json", "food-log.json", "jobs.json"]));
    expect(names.some((n) => n.startsWith("logs/"))).toBe(false);
    expect(checkEntries(readTar(tar)).every((c) => c.ok)).toBe(true);
    const restore = fs.mkdtempSync(path.join(os.tmpdir(), "navfit-restore-"));
    fs.mkdirSync(path.join(restore, "data"));
    fs.writeFileSync(path.join(restore, "export.tar"), tar);
    execFileSync("tar", ["-xf", path.join(restore, "export.tar"), "-C", path.join(restore, "data")]);
    for (const name of names) expect(fs.readFileSync(path.join(restore, "data", name)).equals(fs.readFileSync(path.join(m.data, name))), name).toBe(true);
    const copy = make({ root: restore });
    const a = await (await m.phone("/health/days?days=30")).json();
    const b = await (await copy.phone("/health/days?days=30")).json();
    expect({ ...b, updatedAt: "" }).toEqual({ ...a, updatedAt: "" });
  });

  it("writes navfit-YYYY-MM-DD.tar.gz owner-only, checks each store's shape, and keeps the newest 30", async () => {
    const m = make();
    await upload(m);
    fs.mkdirSync(m.settings.backupsRoot, { recursive: true });
    for (let i = 1; i <= 31; i++) fs.writeFileSync(path.join(m.settings.backupsRoot, `navfit-2026-10-${String(i).padStart(2, "0")}.tar.gz`), "");
    const result = await m.service.backupNow(Date.parse("2026-11-30T02:30:00Z"));
    expect(path.basename(result.file)).toBe("navfit-2026-11-30.tar.gz");
    expect(result.ok).toBe(true);
    expect(result.checks.map((c) => c.name)).toContain("apple-health-summaries.json");
    expect(fs.statSync(result.file).mode & 0o777).toBe(0o600);
    const kept = fs.readdirSync(m.settings.backupsRoot).sort();
    expect(kept).toHaveLength(30);
    expect(kept.at(-1)).toBe("navfit-2026-11-30.tar.gz");
    expect(kept[0]).toBe("navfit-2026-10-03.tar.gz");
    const entries = readTar(gunzipSync(fs.readFileSync(result.file)));
    expect(entries.find((e) => e.name === "apple-health-summaries.json")!.data.equals(fs.readFileSync(path.join(m.data, "apple-health-summaries.json")))).toBe(true);
    expect((await (await m.lan("/healthz")).json()).backup).toMatchObject({ ok: true, file: "navfit-2026-11-30.tar.gz" });
  });

  it("says when a store does not match its shape", async () => {
    const m = make();
    fs.mkdirSync(m.data, { recursive: true });
    fs.writeFileSync(path.join(m.data, "food-log.json"), JSON.stringify({ entries: "nope" }));
    const result = await m.service.backupNow(Date.parse("2026-11-30T02:30:00Z"));
    expect(result.ok).toBe(false);
    expect(result.checks.find((c) => c.name === "food-log.json")!.ok).toBe(false);
  });

  it("runs at 03:30 Berlin time, winter and summer", () => {
    expect(new Date(nextBackup(Date.parse("2026-11-29T22:00:00Z"), "03:30", "Europe/Berlin")).toISOString()).toBe("2026-11-30T02:30:00.000Z");
    expect(new Date(nextBackup(Date.parse("2026-11-30T01:00:00Z"), "03:30", "Europe/Berlin")).toISOString()).toBe("2026-11-30T02:30:00.000Z");
    expect(new Date(nextBackup(Date.parse("2026-07-01T00:00:00Z"), "03:30", "Europe/Berlin")).toISOString()).toBe("2026-07-01T01:30:00.000Z");
    expect(new Date(nextBackup(Date.parse("2026-03-28T12:00:00Z"), "03:30", "Europe/Berlin")).toISOString()).toBe("2026-03-29T01:30:00.000Z");
  });
});

describe("timers, the zone header and Oura", () => {
  it("closes every timer it started", () => {
    const m = make();
    const count = () => process.getActiveResourcesInfo().filter((r) => r === "Timeout").length;
    const before = count();
    m.service.startTimers();
    expect(count()).toBeGreaterThan(before);
    m.service.stopTimers();
    expect(count()).toBe(before);
  });

  it("takes today from X-NavFit-Zone when the phone sends a zone it knows, and ignores anything else", async () => {
    vi.useFakeTimers({ toFake: ["Date"], now: Date.parse("2026-11-29T20:00:00Z") });
    const m = make();
    const ask = async (zone?: string) => (await (await m.phone("/health/days?days=1", zone ? { headers: { "x-navfit-zone": zone } } : {})).json()).today;
    expect(await ask()).toBe("2026-11-29");
    expect(await ask("Pacific/Kiritimati")).toBe("2026-11-30");
    expect(await ask("America/Los_Angeles")).toBe("2026-11-29");
    expect(await ask("Not/AZone")).toBe("2026-11-29");
    expect(await ask("../../etc/passwd")).toBe("2026-11-29");
  });

  it("keeps Oura off unless asked, with no network call", async () => {
    const calls: string[] = [];
    const real = globalThis.fetch;
    globalThis.fetch = (async (url: string | URL) => { calls.push(String(url)); throw new Error("no network in tests"); }) as typeof fetch;
    try {
      const m = make();
      expect(m.settings.oura).toBe(false);
      expect((await (await m.lan("/healthz")).json()).oura).toMatchObject({ state: "off", checkedAt: null });
      expect((await (await m.phone("/health/days?days=1")).json()).ouraCheckedAt).toBeNull();
      expect(calls).toEqual([]);
    } finally { globalThis.fetch = real; }
  });

  it("lets one process only refresh Oura", () => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), "navfit-oura-lock-"));
    const lock = takeOuraLock(dir);
    fs.writeFileSync(lock.file, JSON.stringify({ host: "another-host", pid: 1 }));
    expect(() => takeOuraLock(dir)).toThrow(/refreshed by another-host/);
    fs.writeFileSync(lock.file, JSON.stringify({ host: os.hostname(), pid: 1 }));
    expect(() => takeOuraLock(dir)).toThrow(/refreshed by process 1/);
    // A lock left by a process that has gone is taken over.
    fs.writeFileSync(lock.file, JSON.stringify({ host: os.hostname(), pid: 2_147_000_000 }));
    const again = takeOuraLock(dir);
    expect(JSON.parse(fs.readFileSync(again.file, "utf8")).pid).toBe(process.pid);
    again.release();
    expect(fs.existsSync(again.file)).toBe(false);
    fs.rmSync(dir, { recursive: true, force: true });
  });

  it("with Oura switched on, takes the lock and serves the refresher's snapshot", async () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), "navfit-oura-on-"));
    const { createService } = await import("../src/service");
    const { loadSettings } = await import("../src/settings");
    const settings = loadSettings({ NAVFIT_DATA: path.join(root, "data"), NAVFIT_SECRETS: path.join(root, "secrets"), NAVFIT_TIMERS: "off", NAVFIT_OURA: "on" });
    const service = createService(settings, { log: () => {} });
    expect(fs.existsSync(path.join(root, "data", "oura.lock"))).toBe(true);
    // No oura.env in the folder: the refresher answers "setup" without a network call.
    const card = await service.lanApp.request("http://x/healthz");
    expect((await card.json()).oura).toMatchObject({ state: "starting", checkedAt: null });
    expect(() => createService(settings, { log: () => {} })).not.toThrow();
    service.stopTimers();
    fs.rmSync(root, { recursive: true, force: true });
  });
});
