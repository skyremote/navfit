// The NavFit service: the stores, the job queue, the timers and the two listeners' routes, put together.
// The job queue works out meals, day summaries and described workouts (contract addendum 1).
// The public listener (behind your https proxy or tunnel) serves the phone's five routes, /reader/card,
// /healthz and /oura/callback. The LAN listener serves /reader/card, /healthz, /internal/jobs/* (the worker),
// /admin/export, /oura/connect, /oura/callback and, unless NAVFIT_LAN_PHONE=off, the same five phone routes
// behind the same phone token. /internal/*, /admin/* and /oura/connect are never on the public listener.
import fs from "node:fs";
import path from "node:path";
import { Hono, type Context } from "hono";
import type { z } from "zod";
import { localDateKey } from "@navaigate/navfit-core/health-data";
import { foodResult, isoDay } from "@navaigate/navfit-core/food";
import type { ouraSnapshotSchema } from "@navaigate/navfit-core/oura";
import { checkSummary, factNumbers, matching, nightBasis, requiredNumbers, summariesForFeed, summaryFacts, type SummaryFacts, type SummaryVersion } from "@navaigate/navfit-core/summary";
import { cardSessions, navfitDay, navfitMinutesByDay, navfitStrengthByDay, openDescriptions } from "@navaigate/navfit-core/workouts";
import { createAppleHealth } from "./apple-health";
import { createDescribe } from "./describe";
import { createPictureStore } from "./pictures";
import { exportTar, nextBackup, runBackup } from "./backup";
import { createFood, createFoodRoute, createFoodStore } from "./food";
import { createLimiter, createRequestLog, takeOuraLock, tokenKey } from "./guards";
import { createJobs, type FailCode, type Job, type JobHandler } from "./jobs";
import { createOura, ouraCallbackPath } from "./oura";
import { writeAudit } from "./recovery-audit";
import { createHealthDays } from "./routes/health-days";
import { createHealthIngest } from "./routes/health-ingest";
import { createHealthNow } from "./routes/health-now";
import { bearerOf, createClients, namedToken, plainToken, secretFiles, type Settings } from "./settings";
import { hasPhoneToken } from "./token";
import { writeFileAtomicIfChanged } from "./atomic";
import { createSummary, createSummaryStore } from "./summary";
import { createWorkoutStore, createWorkoutsRoute } from "./workouts";

type Oura = z.infer<typeof ouraSnapshotSchema>;
export type OuraSource = (timeZone: string, fresh?: boolean) => Promise<Oura>;

export const phonePaths = ["/health/ingest", "/health/now", "/health/days", "/health/food", "/health/workouts"];
const otherBodyLimit = 16 * 1024;
/** A worker's answer: a described workout of 30 exercises with 20 sets each is larger than 16 KB. */
const resultBodyLimit = 128 * 1024;
const version = "0.1.0";
/**
 * What /health/ingest stores beyond the first upload shape (upload contract v1): the Watch
 * whole night and the heart-rate bands. Unauthenticated on both listeners, so the phone knows when to send
 * its 120-day history with the new fields once. It says nothing about the person.
 */
export const ingestFlags = { watchNight: 1, hrBands: 1 } as const;

const json = (status: number, body: unknown, headers: Record<string, string> = {}) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json", "cache-control": "no-store", ...headers } });
const refuse = (status: number, error: string, headers?: Record<string, string>) => json(status, { ok: false, error }, headers);
const unauthorised = () => refuse(401, "Missing or wrong token.", { "www-authenticate": "Bearer" });

/** A small JSON body for the LAN routes, at most 16 KB (or `limit`), by the declared length and by the bytes read. */
async function smallJson(request: Request, limit = otherBodyLimit): Promise<{ value: unknown } | { response: Response }> {
  const tooLarge = `The request is larger than ${Math.round(limit / 1024)} KB.`;
  const declared = Number(request.headers.get("content-length"));
  if (Number.isFinite(declared) && declared > limit) return { response: refuse(413, tooLarge) };
  const reader = request.body?.getReader();
  const chunks: Uint8Array[] = [];
  let length = 0;
  if (reader) {
    for (;;) {
      const part = await reader.read();
      if (part.done) break;
      length += part.value.length;
      if (length > limit) { await reader.cancel(); return { response: refuse(413, tooLarge) }; }
      chunks.push(part.value);
    }
  }
  const text = Buffer.concat(chunks).toString("utf8");
  if (!text) return { value: {} };
  try { return { value: JSON.parse(text) }; } catch { return { response: refuse(400, "The request is not valid JSON.") }; }
}

/** Oura's state as /healthz says it: "off", "starting" (no check yet), "ready", "signed out", "not set up", "unavailable", "locked" or "not writable". */
export type OuraState = { state: string; checkedAt: string | null; lastAsked: string | null; message: string | null };
/** Ready means a real snapshot: only then may anything be written from what Oura gave (start-order safety). */
export const ouraReady = (snapshot: Oura | null | undefined): snapshot is Oura => !!snapshot && snapshot.status === "ready" && snapshot.days.length > 0;
const ouraWords: Record<Oura["status"], string> = { ready: "ready", connect: "signed out", setup: "not set up", unavailable: "unavailable" };

/** What the worker last said about its Claude sign-in (POST /internal/worker/status). */
export type WorkerStatus = { checkedAt: string; signedIn: boolean | null; method: string | null; subscription: string | null; expiresAt: string | null; note: string | null };
/** Days before the sign-in ends that the warning shows. */
export const signinWarningDays = 14;

export function createService(settings: Settings, deps: { oura?: OuraSource; log?: (message: string) => void; now?: () => number } = {}) {
  const clock = deps.now ?? Date.now;
  const log = deps.log ?? ((message: string) => console.log(JSON.stringify({ time: new Date().toISOString(), message })));
  const data = settings.dataRoot;
  const secrets = secretFiles(settings);
  fs.mkdirSync(data, { recursive: true, mode: 0o700 });

  // MARK: Stores
  const apple = createAppleHealth(data);
  const foodStore = createFoodStore(data);
  const summaryStore = createSummaryStore(data);
  const workouts = createWorkoutStore(data, { log });
  const auditFile = path.join(data, "recovery-audit.json");

  // MARK: Oura (off unless the settings say on; one refresher only)
  let ouraLock: { release(): void } | null = null;
  let source: OuraSource;
  /** The sign-in with the user's own Oura developer app: set only while this process holds the Oura lock. */
  let ouraSignIn: Pick<ReturnType<typeof createOura>, "start" | "callback"> | null = null;
  const ouraOn = !!deps.oura || settings.oura;
  const ouraState: OuraState = { state: ouraOn ? "starting" : "off", checkedAt: null, lastAsked: null, message: null };
  const notRefreshing = (state: string, message: string): OuraSource => {
    ouraState.state = state;
    ouraState.message = message;
    log(`Oura: ${message}`);
    return async () => ({ status: "setup", checkedAt: null, days: [], message: null });
  };
  if (deps.oura) source = deps.oura;
  else if (settings.oura) {
    // Its folder must take a write before the first refresh: a refresh token may work once only, and a
    // refresh whose new tokens cannot be saved would lose the sign-in.
    let writable = true;
    try { fs.mkdirSync(settings.ouraDir, { recursive: true, mode: 0o700 }); fs.accessSync(settings.ouraDir, fs.constants.W_OK); } catch { writable = false; }
    if (!writable) source = notRefreshing("not writable", `${settings.ouraDir} cannot be written; Oura is not refreshed.`);
    else {
      try { ouraLock = takeOuraLock(data, settings.instance); } catch (error) { ouraLock = null; source = notRefreshing("locked", error instanceof Error ? error.message : String(error)); }
      if (ouraLock) {
        const real = createOura(settings.ouraDir);
        ouraSignIn = real;
        source = (timeZone, fresh) => real.snapshot(timeZone, { fresh });
      } else source ??= notRefreshing("locked", "The Oura lock could not be taken.");
    }
  } else {
    source = async () => ({ status: "setup", checkedAt: null, days: [], message: null });
  }
  /** The snapshot the last Oura read gave, so an answer can tell words written from a night that has since changed. */
  let latestOura: Oura | null = null;
  /** Every Oura read goes through here, so /healthz knows the last state without asking Oura itself. */
  const oura: OuraSource = async (timeZone, fresh) => {
    if (!ouraOn || ouraState.state === "locked" || ouraState.state === "not writable") return source(timeZone, fresh);
    ouraState.lastAsked = new Date(clock()).toISOString();
    try {
      const got = await source(timeZone, fresh);
      ouraState.state = ouraWords[got.status] ?? got.status;
      ouraState.checkedAt = got.checkedAt;
      ouraState.message = got.message;
      latestOura = got;
      return got;
    } catch (error) {
      ouraState.state = "unavailable";
      ouraState.message = error instanceof Error ? error.message.slice(0, 200) : "Oura could not be asked.";
      throw error;
    }
  };

  // MARK: The worker's own report on its Claude sign-in (kept across restarts)
  const workerFile = path.join(data, "worker-status.json");
  let workerStatus: WorkerStatus | null = null;
  try { workerStatus = JSON.parse(fs.readFileSync(workerFile, "utf8")) as WorkerStatus; } catch { workerStatus = null; }
  /** The worker's state for /healthz and the card, with the warning 14 days before the sign-in ends. */
  function workerView() {
    if (!workerStatus) return { checkedAt: null, signedIn: null, method: null, subscription: null, expiresAt: null, daysLeft: null, stale: true, warning: null as string | null };
    const daysLeft = workerStatus.expiresAt ? Math.floor((Date.parse(workerStatus.expiresAt) - clock()) / 86_400_000) : null;
    // More than two days without a report: the worker is off or cannot reach the app.
    const stale = clock() - Date.parse(workerStatus.checkedAt) > 2 * 86_400_000;
    const warning = workerStatus.signedIn === false ? "Thinking is signed out: make a new sign-in with claude setup-token."
      : daysLeft !== null && daysLeft < 0 ? "The Claude sign-in has ended: make a new one with claude setup-token."
      : daysLeft !== null && daysLeft <= signinWarningDays ? `The Claude sign-in ends in ${daysLeft} day${daysLeft === 1 ? "" : "s"} (${workerStatus.expiresAt!.slice(0, 10)}): make a new one with claude setup-token.`
      : null;
    return { ...workerStatus, daysLeft, stale, warning };
  }
  function thinkingView() {
    const status = jobs.status();
    const worker = workerView();
    // Only a real "not signed in" from the worker changes the words; "could not check" never does.
    const words = worker.signedIn === false && !worker.stale ? "Thinking is signed out" : status.words;
    return { ...status, words, worker };
  }

  // MARK: The job queue and the two engines it feeds
  const handlers: { food?: JobHandler; summary?: JobHandler; workout?: JobHandler } = {};
  const jobs = createJobs(data, handlers);
  const pictures = createPictureStore(data);
  const describe = createDescribe(workouts, jobs, pictures);
  handlers.workout = describe.handler;
  const food = createFood(foodStore, {
    start: (entry) => jobs.enqueue("food", entry.id, { text: entry.text, meal: entry.meal, time: entry.time, photo: entry.photo }),
    remove: (jobId) => jobs.cancel(jobId),
    waitingReason: (jobId) => jobs.waitingReason(jobId),
  }, () => apple.snapshot());
  const summary = createSummary(summaryStore, {
    start: (id, kind, facts) => jobs.enqueue("summary", id, { kind, facts, numbers: factNumbers(facts), required: requiredNumbers(facts), day: facts.day }),
    remove: (jobId) => jobs.cancel(jobId),
  });

  handlers.food = {
    input(job) {
      const photo = typeof job.data.photo === "string" ? job.data.photo : null;
      return {
        kind: "food", text: job.data.text, meal: job.data.meal, time: job.data.time,
        photo: photo ? fs.readFileSync(foodStore.photoPath(photo)).toString("base64") : null,
      };
    },
    check(_job, output) {
      const parsed = foodResult.safeParse(output);
      if (parsed.success) return { value: parsed.data };
      return { problem: "The result does not match the shape: " + parsed.error.issues.slice(0, 3).map((i) => `${i.path.join(".") || "root"} ${i.message}`).join("; ") };
    },
    async apply(job, value) { await food.result(job.ref, value, job.id); },
    async failed(job, reason) {
      await foodStore.change((log) => ({
        log: { ...log, entries: log.entries.map((e) => (e.id === job.ref && e.state !== "ready" ? { ...e, state: "failed" as const, reason, threadId: null } : e)) },
        value: null,
      }));
    },
  };
  handlers.summary = {
    input: (job) => ({ kind: "summary", summaryKind: job.data.kind, facts: job.data.facts }),
    check(job, output) {
      const checked = checkSummary(output, job.data.numbers as string[], (job.data.required as string[] | undefined) ?? []);
      return "problem" in checked ? checked : { value: output };
    },
    async apply(job, value) { await summary.result(job.ref, value, job.id); },
    async failed(job) {
      await summaryStore.change((log) => ({ log: log.pending?.id === job.ref ? { ...log, pending: null } : log, value: null }));
    },
    // A pause for the allowance gives back the day's start: it must not use up one of the three.
    async paused(job) {
      if (job.data.refunded) return;
      const day = String(job.data.day);
      await summaryStore.change((log) => ({ log: { ...log, starts: { ...log.starts, [day]: Math.max(0, (log.starts[day] ?? 0) - 1) } }, value: null }));
      return { ...job.data, refunded: true };
    },
  };

  // MARK: The day summary check (every five minutes, 20 seconds after the start, after each health/now)
  const navfitMinutes = () => navfitMinutesByDay(workouts.safeRead());
  const navfitStrength = () => navfitStrengthByDay(workouts.safeRead());
  const todayFacts = async (ouraNow: Oura): Promise<SummaryFacts> => {
    let eaten = null;
    try { eaten = food.now(); } catch { /* the words go out without food */ }
    const today = localDateKey(Date.now());
    return summaryFacts(ouraNow, apple.snapshot(), eaten, today, navfitDay(workouts.safeRead(), today));
  };
  let summaryChecking = false;
  async function checkSummaryNow() {
    if (summaryChecking) return;
    summaryChecking = true;
    try {
      // A summary whose job is still waiting (queued, leased or paused for the allowance) is never given up.
      const pending = summaryStore.read().pending;
      if (pending?.threadId && jobs.alive(pending.threadId)) return;
      // Start-order safety: no summary from a day without Oura. It would be written from the Watch alone
      // and use up one of the day's three; the check runs again once Oura is ready.
      const timeZone = Intl.DateTimeFormat().resolvedOptions().timeZone || "UTC";
      const ouraNow = await oura(timeZone).catch(() => null);
      if (!ouraReady(ouraNow)) return;
      await summary.check(await todayFacts(ouraNow));
    } catch { /* tried again at the next check */ } finally { summaryChecking = false; }
  }

  // MARK: Only words that match the night
  /**
   * Today's versions that still match last night's numbers in the latest Oura snapshot. Each answer reads
   * Oura before it reads the summaries, so it never carries words written from a night that has since
   * changed, even in the minutes before the next check withdraws them. Without a ready snapshot, on any
   * other day, or when the sums fail, nothing is left out.
   */
  function matchingToday(day: string, versions: SummaryVersion[]): SummaryVersion[] {
    if (!versions.some((v) => v.basis) || !ouraReady(latestOura) || day !== localDateKey(Date.now())) return versions;
    try { return matching(versions, nightBasis(latestOura, apple.snapshot(), day)); } catch { return versions; }
  }
  const summaryDay = (day: string): SummaryVersion[] => matchingToday(day, summary.day(day));
  const summaryDays = (): Record<string, SummaryVersion[]> => {
    const all: Record<string, SummaryVersion[]> = summary.all();
    const today = localDateKey(Date.now());
    return all[today] ? { ...all, [today]: matchingToday(today, all[today]) } : all;
  };

  // MARK: The phone routes
  const tokenFile = secrets.phone;
  const clients = createClients(secrets.clients);
  /** A named client with the "health" scope may use the five phone routes too. */
  const also = (request: Request) => !!clients.withScope(request, "health");
  const ingest = createHealthIngest({ tokenFile, also, snapshot: () => apple.snapshot(), save: (days) => apple.save(days) });
  const now = createHealthNow({ oura, apple: () => apple.snapshot(), food: () => food.now(), summary: summaryDay, navfitMinutes, strength: navfitStrength, tokenFile, also });
  // The recovery record is written only from a real Oura snapshot (start-order safety).
  const days = createHealthDays({ oura, apple: () => apple.snapshot(), audit: (results, snapshot) => { if (ouraReady(snapshot)) writeAudit(results, auditFile); }, summaries: summaryDays, navfitMinutes, strength: navfitStrength, tokenFile, also });
  const foodRoute = createFoodRoute(food, tokenFile, also);
  const workoutsRoute = createWorkoutsRoute(workouts, tokenFile, also, describe, pictures);

  /**
   * Who a request's token belongs to, whatever the route: the phone, a named client, a reader, an admin or
   * the worker. Used for the request log and so that failed sign-ins never block a valid token.
   */
  function identify(request: Request): string | null {
    if (!bearerOf(request)) return null;
    if (hasPhoneToken(request, tokenFile)) return "phone";
    const client = clients.of(request);
    if (client) return `client:${client.name}`;
    const reader = namedToken(request, secrets.readers);
    if (reader) return `reader:${reader}`;
    const admin = namedToken(request, secrets.admins);
    if (admin) return `admin:${admin}`;
    if (plainToken(request, secrets.worker)) return "worker";
    return null;
  }

  // MARK: Guards
  const requestLog = createRequestLog(data, settings.logDays);
  const phoneLimit = createLimiter(120);
  const otherLimit = createLimiter(120);
  const failedSignIns = createLimiter(10);
  let lastBackup: { at: string; ok: boolean; file: string } | null = null;

  /**
   * The address failed sign-ins are counted by. Behind a Cloudflare Tunnel every request comes from
   * cloudflared, so with NAVFIT_BEHIND_CLOUDFLARE=on the public listener takes Cloudflare's
   * CF-Connecting-IP (the socket address when it is absent). Otherwise, and always on the LAN listener,
   * the socket address is used and the header is ignored.
   */
  function address(c: Context, listener: "public" | "lan") {
    const socket = (c.env as { incoming?: { socket?: { remoteAddress?: string } } } | undefined)?.incoming?.socket?.remoteAddress ?? "local";
    if (listener === "lan" || !settings.behindCloudflare) return socket;
    const given = c.req.header("cf-connecting-ip")?.trim();
    return given && given.length <= 64 && /^[0-9A-Fa-f.:]+$/.test(given) ? given : socket;
  }

  function build(listener: "public" | "lan") {
    const app = new Hono();
    app.use("*", async (c, next) => {
      const started = performance.now();
      const where = address(c, listener);
      const who = identify(c.req.raw);
      if (who) c.set("client" as never, who as never);
      // A valid token always passes the failed sign-in limit: a stranger's wrong guesses from the same
      // address (behind a proxy or tunnel, all one address) never lock the phones out.
      if (!who && failedSignIns.full(where)) {
        c.res = refuse(429, "Too many failed sign-ins. Wait a minute.", { "retry-after": "60" });
      } else {
        const bearer = bearerOf(c.req.raw);
        const phone = phonePaths.includes(c.req.path);
        if (bearer && !(phone ? phoneLimit : otherLimit).take(tokenKey(bearer))) c.res = refuse(429, "Too many requests. Wait a minute.", { "retry-after": "60" });
        else await next();
        if (c.res.status === 401 && !who) failedSignIns.add(where);
      }
      let bytesOut = Number(c.res.headers.get("content-length"));
      if (!Number.isFinite(bytesOut) || !c.res.headers.has("content-length")) {
        try { bytesOut = (await c.res.clone().arrayBuffer()).byteLength; } catch { bytesOut = 0; }
      }
      const client = (c.res.status === 401 || c.res.status === 429) && !who ? "unknown" : (c.get("client" as never) as string | undefined) ?? "none";
      requestLog.write({
        time: new Date().toISOString(), method: c.req.method, path: c.req.path, status: c.res.status,
        ms: Math.round(performance.now() - started), client, bytesIn: Number(c.req.header("content-length") ?? 0) || 0,
        bytesOut, listener, cfRay: c.req.header("cf-ray") ?? null,
      });
      return c.res;
    });

    // The public answer says only that the service is up; the detail stays on the LAN listener.
    app.get("/healthz", () => {
      if (listener === "public") return json(200, { ok: true, service: "navfit", version, ingest: ingestFlags });
      const thinking = thinkingView();
      return json(200, {
        ok: true, service: "navfit", version, ingest: ingestFlags, thinking: thinking.words, jobs: { queued: thinking.queued, leased: thinking.leased, paused: thinking.paused, workoutsToday: thinking.workoutsToday },
        worker: thinking.worker, oura: { ...ouraState }, backup: lastBackup,
      });
    });

    app.get("/reader/card", async (c) => {
      // A reader token (reader-tokens.json) or a named client with the "reader" scope.
      const reader = namedToken(c.req.raw, secrets.readers);
      const client = reader ? null : clients.withScope(c.req.raw, "reader");
      if (!reader && !client) return unauthorised();
      const asked = c.req.query("day");
      if (asked && !isoDay.safeParse(asked).success) return refuse(400, "day must look like 2026-11-29.");
      const timeZone = Intl.DateTimeFormat().resolvedOptions().timeZone || "UTC";
      const state = workouts.safeRead();
      const today = localDateKey(Date.now());
      return json(200, {
        ok: true, updatedAt: new Date().toISOString(), today, day: asked || today,
        oura: await oura(timeZone).catch(() => null),
        apple: apple.snapshot(),
        food: food.day(asked || undefined),
        summaries: summariesForFeed(summaryDays(), today),
        // Described workouts of the day still being worked out (or failed), so a dashboard can say "working it out".
        // strength: every finished session by day with minutes and effort, for Strain t2 on the card (navfit-scores.ts).
        workouts: { sessions: cardSessions(state), minutes: Object.fromEntries(navfitMinutesByDay(state)), strength: Object.fromEntries(navfitStrengthByDay(state)), describing: openDescriptions(state, asked || today) },
        agentWrites: [],
        thinking: thinkingView(),
      });
    });

    // Oura's redirect back after the sign-in, on both listeners: the redirect address may name either.
    // Only a sign-in started on the LAN listener (below) and still pending is ever completed.
    app.get(ouraCallbackPath, (c) => (ouraSignIn ? ouraSignIn.callback(c.req.url) : refuse(404, "Not found.")));

    if (listener === "public" || settings.lanPhone) {
      app.post("/health/ingest", (c) => ingest.handle(c.req.raw));
      app.get("/health/now", async (c) => {
        const answer = await now.handle(c.req.raw);
        if (answer.ok) void checkSummaryNow();
        return answer;
      });
      app.get("/health/days", (c) => days.handle(c.req.raw));
      app.on(["GET", "POST"], "/health/food", (c) => foodRoute.handle(c.req.raw));
      app.on(["GET", "POST"], "/health/workouts", (c) => workoutsRoute.handle(c.req.raw));
    }

    if (listener === "lan") {
      // Starts the Oura sign-in: open it in a browser on the home network. LAN only, so no stranger on the
      // internet can start one.
      app.get("/oura/connect", () => {
        if (!ouraSignIn) return refuse(409, ouraOn ? `Oura is not refreshed here: ${ouraState.message ?? ouraState.state}.` : "Oura is off. Set NAVFIT_OURA=on and restart the server.");
        try {
          return new Response(null, { status: 302, headers: { location: ouraSignIn.start().url, "cache-control": "no-store", "referrer-policy": "no-referrer" } });
        } catch (error) {
          return refuse(409, error instanceof Error ? error.message : "Oura is not set up.");
        }
      });
      const worker = (c: Context) => plainToken(c.req.raw, secrets.worker);
      app.post("/internal/jobs/lease", async (c) => {
        if (!worker(c)) return unauthorised();
        const job = await jobs.lease();
        return job ? json(200, { ok: true, job }) : new Response(null, { status: 204 });
      });
      app.post("/internal/jobs/:id/result", async (c) => {
        if (!worker(c)) return unauthorised();
        const body = await smallJson(c.req.raw, resultBodyLimit);
        if ("response" in body) return body.response;
        const outcome = await jobs.result(c.req.param("id"), (body.value as { output?: unknown }).output);
        return json(outcome.status, outcome.body);
      });
      app.post("/internal/jobs/:id/fail", async (c) => {
        if (!worker(c)) return unauthorised();
        const body = await smallJson(c.req.raw);
        if ("response" in body) return body.response;
        const got = body.value as { code?: unknown; text?: unknown; resetAt?: unknown };
        const codes: FailCode[] = ["allowance", "signin", "invalid", "timeout", "other"];
        if (!codes.includes(got.code as FailCode)) return refuse(400, `code must be one of ${codes.join(", ")}.`);
        const outcome = await jobs.fail(c.req.param("id"), got.code as FailCode, typeof got.text === "string" ? got.text : "", typeof got.resetAt === "string" ? got.resetAt : undefined);
        return json(outcome.status, outcome.body);
      });
      // The worker's daily report on its Claude sign-in. It never carries the sign-in itself.
      app.post("/internal/worker/status", async (c) => {
        if (!worker(c)) return unauthorised();
        const body = await smallJson(c.req.raw);
        if ("response" in body) return body.response;
        const got = body.value as Record<string, unknown>;
        const text = (v: unknown, max = 80) => (typeof v === "string" && v.trim() ? v.trim().slice(0, max) : null);
        const when = (v: unknown) => (typeof v === "string" && Number.isFinite(Date.parse(v)) ? new Date(Date.parse(v)).toISOString() : null);
        if (got.signedIn !== true && got.signedIn !== false && got.signedIn !== null) return refuse(400, "signedIn must be true, false or null.");
        workerStatus = {
          checkedAt: new Date(clock()).toISOString(), signedIn: got.signedIn as boolean | null, method: text(got.method),
          subscription: text(got.subscription), expiresAt: when(got.expiresAt), note: text(got.note, 200),
        };
        try { writeFileAtomicIfChanged(workerFile, JSON.stringify(workerStatus)); } catch { /* kept in memory */ }
        return json(200, { ok: true, worker: workerView() });
      });
      app.get("/admin/export", async (c) => {
        const admin = namedToken(c.req.raw, secrets.admins);
        if (!admin) return unauthorised();
        const tar = await exportTar(data, holdAll);
        return new Response(new Uint8Array(tar), { status: 200, headers: { "content-type": "application/x-tar", "content-disposition": `attachment; filename="navfit-export-${localDateKey(Date.now())}.tar"`, "cache-control": "no-store" } });
      });
    }

    app.notFound(() => refuse(404, "Not found."));
    app.onError((error) => { log(`Unhandled error: ${error instanceof Error ? error.message : String(error)}`); return refuse(500, "Something went wrong."); });
    return app;
  }

  /** Every store held at once, the queue first (the order the queue itself takes them in). */
  const holdAll = <T>(work: () => T): Promise<T> =>
    jobs.hold(() => foodStore.hold(() => summaryStore.hold(() => workouts.hold(work)))) as Promise<T>;

  // MARK: Timers, closed on stop
  const timers: Array<ReturnType<typeof setTimeout>> = [];
  let backupTimer: ReturnType<typeof setTimeout> | null = null;
  async function backupNow(at = Date.now()) {
    const result = await runBackup({ dataRoot: data, backupsRoot: settings.backupsRoot, zone: settings.backupZone, kept: settings.backupsKept, now: at, hold: holdAll });
    lastBackup = { at: new Date(at).toISOString(), ok: result.ok, file: path.basename(result.file) };
    if (!result.ok) log(`Backup ${path.basename(result.file)}: a store did not match its shape: ${result.checks.filter((c) => !c.ok).map((c) => `${c.name} (${c.problem})`).join("; ")}`);
    requestLog.prune();
    return result;
  }
  function scheduleBackup() {
    const at = nextBackup(Date.now(), settings.backupAt, settings.backupZone);
    backupTimer = setTimeout(() => { void backupNow().catch((e) => log(`Backup failed: ${e instanceof Error ? e.message : String(e)}`)).finally(scheduleBackup); }, Math.max(1000, at - Date.now()));
  }
  /** Pictures older than 7 days, or of a description gone or withdrawn, are deleted (addendum 2). */
  async function sweepPictures() {
    try {
      const state = workouts.safeRead();
      return pictures.sweep((id) => { const d = state.descriptions?.[id]; return !!d && d.deleted !== true; });
    } catch { return 0; }
  }
  function startTimers() {
    timers.push(setInterval(() => { void food.sweep().catch(() => {}); void jobs.sweep().catch(() => {}); void describe.reconcile().catch(() => {}); }, 30_000));
    timers.push(setInterval(() => void checkSummaryNow(), 5 * 60_000));
    timers.push(setTimeout(() => void checkSummaryNow(), 20_000));
    timers.push(setInterval(() => { phoneLimit.prune(); otherLimit.prune(); failedSignIns.prune(); }, 60_000));
    timers.push(setTimeout(() => void sweepPictures(), 60_000));
    timers.push(setInterval(() => void sweepPictures(), 60 * 60_000));
    scheduleBackup();
  }
  function stopTimers() {
    for (const timer of timers.splice(0)) clearTimeout(timer);
    if (backupTimer) clearTimeout(backupTimer);
    backupTimer = null;
    ouraLock?.release();
    ouraLock = null;
  }

  return {
    publicApp: build("public"),
    lanApp: build("lan"),
    startTimers, stopTimers, backupNow, checkSummaryNow, sweepPictures,
    parts: { apple, food, foodStore, summary, summaryStore, workouts, jobs, describe, pictures, requestLog, holdAll, ouraState, workerView },
  };
}
export type Service = ReturnType<typeof createService>;
export type { Job };
