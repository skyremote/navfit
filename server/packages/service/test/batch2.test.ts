// The failed sign-in limit behind a tunnel, named client tokens, the short
// public /healthz, Oura switched on (with a fake Oura only), and the worker's report on its Claude sign-in.
import { createHash } from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { afterEach, describe, expect, it, vi } from "vitest";
import { createService } from "../src/service";
import { loadSettings } from "../src/settings";
import { makeService, tokens, writeSecrets } from "./helpers";

let made: Array<ReturnType<typeof makeService>> = [];
const make = (options?: Parameters<typeof makeService>[0]) => { const m = makeService(options); made.push(m); return m; };
const roots: string[] = [];
afterEach(() => {
  vi.useRealTimers();
  for (const m of made) { m.service.stopTimers(); m.cleanup(); }
  made = [];
  for (const root of roots.splice(0)) fs.rmSync(root, { recursive: true, force: true });
});
const hash = (text: string) => createHash("sha256").update(text).digest("hex");
const client = { laptop: "client-laptop-made-up-0123456789abcdef0123456789abcd", reader: "client-reader-made-up-0123456789abcdef0123456789ab", gone: "client-revoked-made-up-0123456789abcdef0123456789a" };
/** Replaces clients.json by rename, the way a careful edit does. */
function writeClients(secrets: string, table: Record<string, unknown>) {
  const temp = path.join(secrets, `clients.json.${Math.random().toString(36).slice(2)}`);
  fs.writeFileSync(temp, JSON.stringify(table), { mode: 0o600 });
  fs.renameSync(temp, path.join(secrets, "clients.json"));
}
const bearer = (token: string, extra: Record<string, string> = {}) => ({ headers: { authorization: `Bearer ${token}`, ...extra } });

describe("the failed sign-in limit behind the tunnel", () => {
  it("public listener: keys the limit on CF-Connecting-IP, and a valid token always passes", async () => {
    vi.useFakeTimers({ toFake: ["Date"], now: Date.parse("2026-11-30T10:00:00Z") });
    const m = make({ env: { NAVFIT_BEHIND_CLOUDFLARE: "on" } });
    writeClients(m.secrets, { "laptop": { sha256: hash(client.laptop), scopes: ["health", "reader"] } });
    const from = (ip: string | null, token = "wrong-token-of-a-stranger") => m.pub("/health/now", bearer(token, ip ? { "cf-connecting-ip": ip } : {}));
    const codes: number[] = [];
    for (let i = 0; i < 11; i++) codes.push((await from("203.0.113.9")).status);
    expect(codes).toEqual([401, 401, 401, 401, 401, 401, 401, 401, 401, 401, 429]);
    // Only that value is locked: another visitor behind the same tunnel is not.
    expect((await from("198.51.100.4")).status).toBe(401);
    // The phone, a named client and a reader from the locked value still pass, with no slowing.
    expect((await from("203.0.113.9", tokens.phone)).status).toBe(200);
    expect((await from("203.0.113.9", client.laptop)).status).toBe(200);
    expect((await m.pub("/reader/card", bearer(tokens.reader, { "cf-connecting-ip": "203.0.113.9" }))).status).toBe(200);
    // A request with no header falls back to the socket address, which is not locked.
    expect((await from(null)).status).toBe(401);
    // A header that is not an address is not trusted as a key: the socket address is used instead.
    expect((await from("not an address; drop table")).status).toBe(401);
    vi.setSystemTime(Date.now() + 61_000);
    expect((await from("203.0.113.9")).status).toBe(401);
  });

  it("public listener without NAVFIT_BEHIND_CLOUDFLARE: the header is ignored, so a new value buys no new count", async () => {
    vi.useFakeTimers({ toFake: ["Date"], now: Date.parse("2026-11-30T10:00:00Z") });
    const m = make();
    expect(m.settings.behindCloudflare).toBe(false);
    for (let i = 0; i < 10; i++) expect((await m.pub("/health/now", bearer("wrong", { "cf-connecting-ip": `203.0.113.${i}` }))).status).toBe(401);
    expect((await m.pub("/health/now", bearer("wrong", { "cf-connecting-ip": "192.0.2.77" }))).status).toBe(429);
    // The phone token still passes.
    expect((await m.pub("/health/now", bearer(tokens.phone))).status).toBe(200);
  });

  it("LAN listener: keys the limit on the socket address and ignores CF-Connecting-IP", async () => {
    vi.useFakeTimers({ toFake: ["Date"], now: Date.parse("2026-11-30T10:00:00Z") });
    const m = make({ env: { NAVFIT_BEHIND_CLOUDFLARE: "on" } });
    for (let i = 0; i < 10; i++) expect((await m.lan("/health/now", bearer("wrong", { "cf-connecting-ip": `203.0.113.${i}` }))).status).toBe(401);
    // A new header value does not buy a new count on the LAN: same socket, so locked.
    expect((await m.lan("/health/now", bearer("wrong", { "cf-connecting-ip": "192.0.2.77" }))).status).toBe(429);
    expect((await m.lan("/health/now", bearer("wrong"))).status).toBe(429);
    // The phone token and the worker token still pass.
    expect((await m.lan("/health/now", bearer(tokens.phone))).status).toBe(200);
    expect((await m.lan("/internal/jobs/lease", { method: "POST", ...bearer(tokens.worker) })).status).toBe(204);
    // The public listener has its own count by its own key.
    expect((await m.pub("/health/now", bearer("wrong", { "cf-connecting-ip": "192.0.2.77" }))).status).toBe(401);
  });
});

describe("named client tokens", () => {
  it("honours each client's scopes, refuses revoked and unknown tokens, and leaves the phone token as it was", async () => {
    const m = make();
    writeClients(m.secrets, {
      "laptop": { sha256: hash(client.laptop), scopes: ["health", "reader"] },
      "tablet": { sha256: hash(client.reader), scopes: ["reader"] },
      "old-mac": { sha256: hash(client.gone), scopes: ["health", "reader"], revoked: "2026-11-30" },
    });
    // reader only: the card, never the health routes.
    expect((await m.lan("/reader/card", bearer(client.reader))).status).toBe(200);
    expect((await m.pub("/reader/card", bearer(client.reader))).status).toBe(200);
    for (const url of ["/health/now", "/health/days?days=7", "/health/food", "/health/workouts"]) expect((await m.pub(url, bearer(client.reader))).status, url).toBe(401);
    // health and reader: every health route on both listeners, and the card.
    for (const url of ["/health/now", "/health/days?days=7", "/health/food", "/health/workouts"]) {
      expect((await m.pub(url, bearer(client.laptop))).status, url).toBe(200);
      expect((await m.lan(url, bearer(client.laptop))).status, url).toBe(200);
    }
    const ingest = await m.pub("/health/ingest", { method: "POST", headers: { authorization: `Bearer ${client.laptop}`, "content-type": "application/json" }, body: JSON.stringify({ days: [] }) });
    expect(ingest.status).not.toBe(401);
    expect((await m.lan("/reader/card", bearer(client.laptop))).status).toBe(200);
    // Revoked and unknown: refused everywhere.
    for (const token of [client.gone, "client-unknown-made-up-0123456789abcdef0123456789ab"]) {
      expect((await m.pub("/health/now", bearer(token))).status).toBe(401);
      expect((await m.lan("/reader/card", bearer(token))).status).toBe(401);
    }
    // No client token opens the worker's or the admin's routes.
    expect((await m.lan("/internal/jobs/lease", { method: "POST", ...bearer(client.laptop) })).status).toBe(401);
    expect((await m.lan("/admin/export", bearer(client.laptop))).status).toBe(401);
    // The phone token: the five routes as before, and still not the card.
    expect((await m.phone("/health/now")).status).toBe(200);
    expect((await m.pub("/reader/card", bearer(tokens.phone))).status).toBe(401);
    // The request log names the client, never the token.
    const log = fs.readdirSync(path.join(m.data, "logs")).map((f) => fs.readFileSync(path.join(m.data, "logs", f), "utf8")).join("");
    expect(log).toContain('"client":"client:laptop"');
    expect(log).toContain('"client":"client:tablet"');
    expect(log).toContain('"client":"phone"');
    for (const secret of [...Object.values(client), tokens.phone]) expect(log).not.toContain(secret);
  });

  it("re-reads clients.json when it changes: a new client works at once, a revoked one stops at once", async () => {
    const m = make();
    expect((await m.pub("/health/now", bearer(client.laptop))).status).toBe(401);
    writeClients(m.secrets, { "laptop": { sha256: hash(client.laptop), scopes: ["health"] } });
    expect((await m.pub("/health/now", bearer(client.laptop))).status).toBe(200);
    expect((await m.pub("/reader/card", bearer(client.laptop))).status).toBe(401);
    writeClients(m.secrets, { "laptop": { sha256: hash(client.laptop), scopes: ["health"], revoked: "2026-11-30" } });
    expect((await m.pub("/health/now", bearer(client.laptop))).status).toBe(401);
    // A broken file gives no clients, and the phone token is unaffected.
    fs.writeFileSync(path.join(m.secrets, "clients.json"), "{ not json");
    expect((await m.pub("/health/now", bearer(client.laptop))).status).toBe(401);
    expect((await m.phone("/health/now")).status).toBe(200);
  });
});

describe("/healthz", () => {
  it("answers only ok, service and version on the public listener; the detail stays on the LAN", async () => {
    const m = make();
    const pub = await (await m.pub("/healthz")).json();
    expect(pub).toEqual({ ok: true, service: "navfit", version: expect.any(String), ingest: { watchNight: 1, hrBands: 1 } });
    const lan = await (await m.lan("/healthz")).json();
    expect(Object.keys(lan)).toEqual(["ok", "service", "version", "ingest", "thinking", "jobs", "worker", "oura", "backup"]);
    expect(lan.ingest).toEqual({ watchNight: 1, hrBands: 1 });
  });
});

// MARK: Oura on, with a fake Oura only

const ouraKeys = "OURA_CLIENT_ID=made-up-client-id\nOURA_CLIENT_SECRET=made-up-client-secret-0123456789\n";
const accessToken = "made-up-access-token-abcdef";
const refreshToken = "made-up-refresh-token-abcdef";
function ouraRoot(options: { tokens?: boolean; expired?: boolean } = {}) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "navfit-oura2-"));
  roots.push(root);
  const dir = path.join(root, "data", "oura");
  fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
  fs.writeFileSync(path.join(dir, "oura.env"), ouraKeys, { mode: 0o600 });
  // Only the keys and the tokens: a refresh needs no redirect address.
  if (options.tokens !== false) {
    fs.writeFileSync(path.join(dir, "oura.tokens.json"), JSON.stringify({ access_token: accessToken, refresh_token: refreshToken, expires_in: 86_400, expiresAt: Date.now() + (options.expired ? -1000 : 86_400_000), clientId: "made-up-client-id" }), { mode: 0o600 });
  }
  writeSecrets(path.join(root, "secrets"));
  return root;
}
function fakeOura(answer: (url: string) => { status: number; body: unknown }) {
  const calls: string[] = [];
  const real = globalThis.fetch;
  globalThis.fetch = (async (input: string | URL, init?: RequestInit) => {
    const url = String(input);
    calls.push(url);
    if (!url.startsWith("https://api.ouraring.com/")) throw new Error(`not Oura: ${url}`);
    void init;
    const { status, body } = answer(url);
    return new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });
  }) as typeof fetch;
  return { calls, restore: () => { globalThis.fetch = real; } };
}
const today = new Date().toISOString().slice(0, 10);
const collection = (url: string) => {
  const name = /usercollection\/([a-z_]+)/.exec(url)?.[1];
  const rows = name === "sleep" ? [{ day: today, type: "long_sleep", total_sleep_duration: 27_000, average_hrv: 45, lowest_heart_rate: 51 }]
    : name === "daily_stress" ? [{ day: today, stress_high: 3600 }]
    : name === "daily_activity" ? [{ day: today, score: 80, steps: 9000 }]
    : [{ day: today, score: 77, contributors: {} }];
  return { data: rows, next_token: null };
};
const settingsFor = (root: string, extra: Record<string, string> = {}) =>
  loadSettings({ NAVFIT_DATA: path.join(root, "data"), NAVFIT_SECRETS: path.join(root, "secrets"), NAVFIT_TIMERS: "off", NAVFIT_OURA: "on", NAVFIT_INSTANCE: "navfit-app", ...extra });

describe("Oura on (NAVFIT_OURA=on), fake Oura only", () => {
  it("reads oura.env and oura.tokens.json without oura.redirect, says ready with its check time, never logs a secret", async () => {
    const root = ouraRoot();
    const fake = fakeOura((url) => ({ status: 200, body: collection(url) }));
    const lines: string[] = [];
    try {
      const service = createService(settingsFor(root), { log: (m) => lines.push(m) });
      expect((await (await service.lanApp.request("http://x/healthz")).json()).oura.state).toBe("starting");
      // /healthz never asks Oura itself.
      expect(fake.calls).toEqual([]);
      const days = await service.publicApp.request("http://x/health/days?days=7", bearer(tokens.phone));
      expect(days.status).toBe(200);
      expect(fake.calls.length).toBeGreaterThan(0);
      expect(fake.calls.every((u) => u.startsWith("https://api.ouraring.com/v2/usercollection/"))).toBe(true);
      const oura = (await (await service.lanApp.request("http://x/healthz")).json()).oura;
      expect(oura.state).toBe("ready");
      expect(Number.isFinite(Date.parse(oura.checkedAt))).toBe(true);
      service.stopTimers();
      const everything = lines.join("\n") + JSON.stringify(oura) + fs.readdirSync(path.join(root, "data", "logs")).map((f) => fs.readFileSync(path.join(root, "data", "logs", f), "utf8")).join("");
      for (const secret of [accessToken, refreshToken, "made-up-client-secret-0123456789"]) expect(everything).not.toContain(secret);
    } finally { fake.restore(); }
  });

  it("refreshes an expired sign-in once, through the atomic helper, and says signed out when Oura refuses it", async () => {
    const root = ouraRoot({ expired: true });
    let refreshes = 0;
    const fake = fakeOura((url) => {
      if (url.endsWith("/oauth/token")) { refreshes++; return { status: 200, body: { access_token: "made-up-new-access", refresh_token: "made-up-new-refresh", expires_in: 86_400 } }; }
      return { status: 200, body: collection(url) };
    });
    try {
      const service = createService(settingsFor(root), { log: () => {} });
      await Promise.all([1, 2, 3].map(() => service.publicApp.request("http://x/health/now", bearer(tokens.phone))));
      expect(refreshes).toBe(1);
      const saved = JSON.parse(fs.readFileSync(path.join(root, "data", "oura", "oura.tokens.json"), "utf8"));
      expect(saved.refresh_token).toBe("made-up-new-refresh");
      expect(fs.statSync(path.join(root, "data", "oura", "oura.tokens.json")).mode & 0o777).toBe(0o600);
      service.stopTimers();
    } finally { fake.restore(); }

    const refused = ouraRoot({ expired: true });
    const no = fakeOura((url) => (url.endsWith("/oauth/token") ? { status: 401, body: { error: "invalid_grant" } } : { status: 200, body: collection(url) }));
    try {
      const service = createService(settingsFor(refused), { log: () => {} });
      await service.publicApp.request("http://x/health/now", bearer(tokens.phone));
      expect((await (await service.lanApp.request("http://x/healthz")).json()).oura.state).toBe("signed out");
      service.stopTimers();
    } finally { no.restore(); }
  });

  it("takes over a lock left by an unclean stop of the same instance, even from a new container", () => {
    const root = ouraRoot();
    fs.writeFileSync(path.join(root, "data", "oura.lock"), JSON.stringify({ host: "navfit-app", pid: 2_147_000_000, at: "2026-11-30T01:00:00Z" }));
    const service = createService(settingsFor(root), { log: () => {} });
    expect(JSON.parse(fs.readFileSync(path.join(root, "data", "oura.lock"), "utf8"))).toMatchObject({ host: "navfit-app", pid: process.pid });
    service.stopTimers();
  });

  it("does not crash when another instance holds the lock: it serves without Oura and says locked", async () => {
    const root = ouraRoot();
    fs.writeFileSync(path.join(root, "data", "oura.lock"), JSON.stringify({ host: "another-host", pid: 1, at: "2026-11-30T01:00:00Z" }));
    const fake = fakeOura((url) => ({ status: 200, body: collection(url) }));
    try {
      const service = createService(settingsFor(root), { log: () => {} });
      expect((await service.publicApp.request("http://x/health/now", bearer(tokens.phone))).status).toBe(200);
      expect(fake.calls).toEqual([]);
      expect((await (await service.lanApp.request("http://x/healthz")).json()).oura.state).toBe("locked");
      service.stopTimers();
    } finally { fake.restore(); }
  });

  it("does not refresh when its folder cannot be written", async () => {
    if (process.getuid?.() === 0) return;
    const root = ouraRoot();
    fs.chmodSync(path.join(root, "data", "oura"), 0o500);
    const fake = fakeOura((url) => ({ status: 200, body: collection(url) }));
    try {
      const service = createService(settingsFor(root), { log: () => {} });
      await service.publicApp.request("http://x/health/now", bearer(tokens.phone));
      expect(fake.calls).toEqual([]);
      expect((await (await service.lanApp.request("http://x/healthz")).json()).oura.state).toBe("not writable");
      service.stopTimers();
    } finally { fake.restore(); fs.chmodSync(path.join(root, "data", "oura"), 0o700); }
  });
});

// MARK: The worker's report on its Claude sign-in

describe("the worker's sign-in report", () => {
  const post = (m: ReturnType<typeof makeService>, body: unknown, token = tokens.worker) =>
    m.lan("/internal/worker/status", { method: "POST", headers: { authorization: `Bearer ${token}`, "content-type": "application/json" }, body: JSON.stringify(body) });

  it("shows the sign-in in /healthz and the card, and warns 14 days before it ends", async () => {
    vi.useFakeTimers({ toFake: ["Date"], now: Date.parse("2026-11-30T10:00:00Z") });
    const m = make();
    expect((await post(m, { signedIn: true }, tokens.phone)).status).toBe(401);
    expect((await m.pub("/internal/worker/status", { method: "POST", ...bearer(tokens.worker) })).status).toBe(404);
    expect((await post(m, { signedIn: true, method: "oauth_token", subscription: "max", expiresAt: "2027-11-30T00:00:00Z" })).status).toBe(200);
    let worker = (await (await m.lan("/healthz")).json()).worker;
    expect(worker).toMatchObject({ signedIn: true, method: "oauth_token", daysLeft: 364, warning: null, stale: false });
    await post(m, { signedIn: true, method: "oauth_token", expiresAt: "2026-12-10T00:00:00Z" });
    worker = (await (await m.lan("/healthz")).json()).worker;
    expect(worker.daysLeft).toBe(9);
    expect(worker.warning).toMatch(/ends in 9 days \(2026-12-10\)/);
    const card = await (await m.lan("/reader/card", bearer(tokens.reader))).json();
    expect(card.thinking.worker.warning).toMatch(/ends in 9 days/);
    // Kept across a restart.
    expect(JSON.parse(fs.readFileSync(path.join(m.data, "worker-status.json"), "utf8")).expiresAt).toBe("2026-12-10T00:00:00.000Z");
  });

  it("says signed out only on a real 'not signed in', never on 'could not check'", async () => {
    const m = make();
    await post(m, { signedIn: null, note: "claude auth status gave no answer" });
    expect((await (await m.lan("/healthz")).json()).thinking).toBe("Ready");
    await post(m, { signedIn: false, method: "none" });
    const health = await (await m.lan("/healthz")).json();
    expect(health.thinking).toBe("Thinking is signed out");
    expect(health.worker.warning).toMatch(/signed out/);
    expect((await post(m, { signedIn: "yes" })).status).toBe(400);
  });
});
