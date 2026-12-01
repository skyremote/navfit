// The Oura refresher. It stays OFF unless the settings switch it on, and only one process may run it
// (takeOuraLock in guards.ts). Its shapes are in core. The sign-in uses the user's own Oura developer
// app: its client id, secret and redirect address are in oura.env (see the README, "Connect Oura").
import { createHash, randomBytes } from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { parseEnv } from "node:util";
import { z } from "zod";
import { writeFileAtomic } from "./atomic";
import { activity, historyDays, ouraNight, ouraParts, partedDay, sleep, stress, tokenFile, tokenResponse, type Config, type Tokens } from "@navaigate/navfit-core/oura";
import { ouraCallbackPath, type ouraSnapshotSchema } from "@navaigate/navfit-core/oura";
export { ouraCallbackPath };
const api = "https://api.ouraring.com";
const userAgent = "NavFit-Oura/1.0";
const dayMs = 86_400_000;
const updateDays = 7;
type Snapshot = z.infer<typeof ouraSnapshotSchema>;
type Keys = Pick<Config, "clientId" | "secret">;
type Day = Snapshot["days"][number];
class OuraError extends Error {
  constructor(readonly status: number, readonly retryAfterMs = 0) { super("Oura request failed"); }
}

function dateKeys(now: number, count: number, timeZone: string) {
  const local = new Intl.DateTimeFormat("en-CA", { year: "numeric", month: "2-digit", day: "2-digit", timeZone }).format(now);
  const today = Date.parse(local + "T00:00:00Z");
  const iso = (shift: number) => new Date(today + shift * dayMs).toISOString().slice(0, 10);
  return { end: iso(1), days: Array.from({ length: count }, (_, i) => iso(i - count + 1)) };
}


const empty = (status: Snapshot["status"], message: string | null = null): Snapshot =>
  ({ status, message, checkedAt: null, days: [] });

/** https anywhere, or http on this machine only; always the path /oura/callback and nothing after it. */
export function validRedirect(redirect: URL) {
  const local = redirect.protocol === "http:" && ["localhost", "127.0.0.1", "[::1]"].includes(redirect.hostname);
  return (redirect.protocol === "https:" || local) && redirect.pathname === ouraCallbackPath &&
    !redirect.username && !redirect.password && !redirect.search && !redirect.hash;
}

export function createOura(dir: string, request = fetch, now = Date.now) {
  const file = path.join(dir, "oura.tokens.json");
  let pending: { config: Config; state: string; verifier: string; expires: number } | null = null;
  let flight: Promise<Snapshot> | null = null;
  let exchange: Promise<void> | null = null;
  let cache: { clientId: string; until: number; anchor: string; historyAt: number | null; snapshot: Snapshot } | null = null;
  /** When Oura was last asked, so a forced check ("fresh") happens at most once a minute. */
  let lastAsked = 0;

  /** The app keys alone, from oura.env: all a refresh needs. The redirect is needed only for a new sign-in (start). */
  function keys(): Keys | null {
    try {
      const values = parseEnv(fs.readFileSync(path.join(dir, "oura.env"), "utf8"));
      const clientId = values.OURA_CLIENT_ID?.trim();
      const secret = values.OURA_CLIENT_SECRET?.trim();
      if (clientId && secret) return { clientId, secret };
    } catch { /* Setup is incomplete. */ }
    return null;
  }

  /**
   * The keys and the redirect address, from oura.env (OURA_REDIRECT_URI, the same address as in the Oura
   * developer app). The address must end in /oura/callback and be https, or http on this machine only
   * (localhost or 127.0.0.1).
   */
  function config(): Config | null {
    try {
      const values = parseEnv(fs.readFileSync(path.join(dir, "oura.env"), "utf8"));
      const clientId = values.OURA_CLIENT_ID?.trim();
      const secret = values.OURA_CLIENT_SECRET?.trim();
      const redirect = new URL(values.OURA_REDIRECT_URI?.trim() ?? "");
      if (clientId && secret && validRedirect(redirect)) return { clientId, secret, redirect };
    } catch { /* Setup is incomplete. */ }
    return null;
  }

  function readTokens(clientId: string): Tokens | null {
    try {
      const result = tokenFile.safeParse(JSON.parse(fs.readFileSync(file, "utf8")));
      return result.success && result.data.clientId === clientId ? result.data : null;
    } catch { return null; }
  }

  async function saveTokens(cfg: Keys, params: Record<string, string>) {
    const reply = await request(api + "/oauth/token", {
      method: "POST",
      headers: { "User-Agent": userAgent, "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({ client_id: cfg.clientId, client_secret: cfg.secret, ...params }),
      signal: AbortSignal.timeout(12_000),
      redirect: "error",
    });
    if (!reply.ok) throw new OuraError(reply.status);
    const data = tokenResponse.parse(await reply.json());
    const tokens: Tokens = { ...data, clientId: cfg.clientId, expiresAt: now() + data.expires_in * 1000 };
    writeFileAtomic(file, JSON.stringify(tokens));
    return tokens;
  }

  function start() {
    const cfg = config();
    if (!cfg) throw new Error("Oura needs OURA_CLIENT_ID, OURA_CLIENT_SECRET and OURA_REDIRECT_URI in oura.env before it can connect.");
    const state = randomBytes(32).toString("base64url");
    const verifier = randomBytes(32).toString("base64url");
    pending = { config: cfg, state, verifier, expires: now() + 15 * 60_000 };
    const url = new URL("https://cloud.ouraring.com/oauth/authorize");
    url.search = new URLSearchParams({
      response_type: "code", client_id: cfg.clientId, redirect_uri: cfg.redirect.href,
      state, scope: "daily", code_challenge_method: "S256",
      code_challenge: createHash("sha256").update(verifier).digest("base64url"),
    }).toString();
    return { url: url.href };
  }

  async function callback(rawUrl: string) {
    const headers = { "Cache-Control": "no-store", "Referrer-Policy": "no-referrer" };
    const { searchParams } = new URL(rawUrl);
    const attempt = pending;
    if (!attempt || attempt.expires <= now() || searchParams.get("state") !== attempt.state) {
      return new Response("This Oura connection link expired. Open /oura/connect on the server again.", { status: 400, headers });
    }
    pending = null;
    const code = searchParams.get("code");
    if (searchParams.has("error") || !code || code.length > 4096 || exchange) {
      return new Response("Oura access was not granted. Open /oura/connect on the server to try again.", { status: 400, headers });
    }
    const previous = flight;
    exchange = (async () => {
      await previous;
      await saveTokens(attempt.config, {
        grant_type: "authorization_code", code, redirect_uri: attempt.config.redirect.href, code_verifier: attempt.verifier,
      });
      cache = null;
    })();
    try {
      await exchange;
      return new Response("Oura is connected. NavFit reads your Oura data from now on; you can close this page.", { status: 200, headers: { ...headers, "Content-Type": "text/plain; charset=utf-8" } });
    } catch {
      return new Response("Oura could not complete the connection. Open /oura/connect on the server and try again.", { status: 502, headers });
    } finally {
      exchange = null;
    }
  }

  async function collection<T extends z.ZodType>(name: string, schema: T, bearer: string, start: string, end: string) {
    const url = new URL(api + "/v2/usercollection/" + name);
    url.search = new URLSearchParams({ start_date: start, end_date: end }).toString();
    const pageSchema = z.object({ data: z.array(schema), next_token: z.string().nullish() });
    const data: Array<z.infer<T>> = [];
    for (let page = 0; page < 5; page++) {
      const reply = await request(url, {
        headers: { Authorization: "Bearer " + bearer, "User-Agent": userAgent },
        signal: AbortSignal.timeout(10_000),
        redirect: "error",
      });
      if (!reply.ok) {
        const retryAfter = reply.headers.get("retry-after");
        const seconds = retryAfter && /^[0-9]+$/.test(retryAfter) ? Number(retryAfter) : 0;
        throw new OuraError(reply.status, Math.min(24 * 60 * 60, seconds) * 1000);
      }
      const result = pageSchema.parse(await reply.json());
      data.push(...result.data);
      if (!result.next_token) return data;
      url.searchParams.set("next_token", result.next_token);
    }
    throw new Error("Oura collection pagination limit reached");
  }

  async function readDays(tokens: Tokens, count: number, at: number, timeZone: string) {
    const { days, end } = dateKeys(at, count, timeZone);
    const read = <T extends z.ZodType>(name: string, schema: T) =>
      collection(name, schema, tokens.access_token, days[0]!, end);
    const optional = <T>(rows: Promise<T[]>): Promise<T[]> => rows.catch((error: unknown) => {
      if (error instanceof OuraError && error.status === 403) return [];
      throw error;
    });
    const [scores, readiness, steps, sessions, stressDays] = await Promise.all([
      read("daily_sleep", partedDay), read("daily_readiness", partedDay), read("daily_activity", activity),
      optional(read("sleep", sleep)), optional(read("daily_stress", stress)),
    ]);
    const byDay = <T extends { day: string }>(rows: T[]) => new Map(rows.map((row) => [row.day, row]));
    const sleepScores = byDay(scores);
    const readinessScores = byDay(readiness);
    const activityDays = byDay(steps);
    const stressByDay = byDay(stressDays);
    const mainSleep = byDay(sessions.filter((row) => row.type === "long_sleep").sort((a, b) => (a.total_sleep_duration ?? 0) - (b.total_sleep_duration ?? 0)));
    return days.map((day): Day => {
      const night = mainSleep.get(day);
      const row: Day = {
        day, sleep: sleepScores.get(day)?.score ?? null, readiness: readinessScores.get(day)?.score ?? null,
        activity: activityDays.get(day)?.score ?? null, steps: activityDays.get(day)?.steps ?? null,
        sleepSeconds: night?.total_sleep_duration ?? null, hrv: night?.average_hrv ?? null,
        restingHeartRate: night?.lowest_heart_rate ?? null, stressSeconds: stressByDay.get(day)?.stress_high ?? null,
      };
      // Oura's part scores and the night's detail come in the same rows: no extra request.
      const readinessParts = ouraParts(readinessScores.get(day)?.contributors);
      const sleepParts = ouraParts(sleepScores.get(day)?.contributors);
      let detail = ouraNight(night);
      const dailyTemperature = readinessScores.get(day)?.temperature_deviation;
      if (detail && detail.temperatureDeviation === undefined && typeof dailyTemperature === "number") detail = { ...detail, temperatureDeviation: dailyTemperature };
      if (readinessParts) row.readinessParts = readinessParts;
      if (sleepParts) row.sleepParts = sleepParts;
      if (detail) row.night = detail;
      return row;
    });
  }

  async function refresh(cfg: Keys, tokens: Tokens, at: number, timeZone: string, anchor: string): Promise<Snapshot> {
    lastAsked = at;
    let until = at + 15 * 60_000;
    let value: Snapshot;
    const previous = cache?.clientId === cfg.clientId ? cache : null;
    let historyAt = previous?.historyAt ?? null;
    const full = historyAt === null || at - historyAt >= dayMs || !previous?.snapshot.checkedAt || previous.anchor > anchor;
    const count = full ? historyDays : updateDays;
    const renew = (current: Tokens) => saveTokens(cfg, { grant_type: "refresh_token", refresh_token: current.refresh_token })
      .catch((error: unknown) => {
        if (error instanceof OuraError && [400, 401].includes(error.status)) throw new OuraError(401);
        throw error;
      });
    try {
      if (tokens.expiresAt - now() < 60_000) tokens = await renew(tokens);
      const recent = await readDays(tokens, count, at, timeZone).catch(async (error: unknown) => {
        if (!(error instanceof OuraError) || error.status !== 401) throw error;
        return readDays(await renew(tokens), count, at, timeZone);
      });
      const cutoff = dateKeys(at, historyDays, timeZone).days[0]!;
      const older = full ? [] : previous!.snapshot.days.filter((day) => day.day >= cutoff && day.day < recent[0]!.day);
      value = { status: "ready", checkedAt: new Date(now()).toISOString(), days: [...older, ...recent], message: null };
      if (full) historyAt = now();
    } catch (error) {
      const status = error instanceof OuraError ? error.status : 0;
      const message = status === 403 ? "Check that Oura granted daily data access and your membership is active."
        : status === 429 ? "Oura is limiting requests. NavFit will retry later."
        : "Oura could not refresh. NavFit will retry shortly.";
      value = status === 401 ? empty("connect", "Oura needs to be reconnected.")
        : previous?.snapshot.checkedAt ? { ...previous.snapshot, message } : empty("unavailable", message);
      until = now() + Math.max(120_000, error instanceof OuraError ? error.retryAfterMs : 0);
    }
    cache = { clientId: cfg.clientId, snapshot: value, until, anchor, historyAt };
    return value;
  }

  /**
   * The Oura days, from the copy kept for 15 minutes. `fresh` (a pull down on the phone) checks Oura
   * again, but at most once a minute and never while Oura asked NavFit to wait after an error.
   */
  async function snapshot(timeZone = "UTC", options: { fresh?: boolean } = {}): Promise<Snapshot> {
    const cfg = keys();
    if (!cfg) return empty("setup");
    if (exchange) return empty("connect");
    const tokens = readTokens(cfg.clientId);
    if (!tokens) return empty("connect");
    const at = now();
    let anchor: string;
    try {
      anchor = dateKeys(at, 1, timeZone).days[0]!;
    } catch {
      timeZone = "UTC";
      anchor = dateKeys(at, 1, timeZone).days[0]!;
    }
    const forced = options.fresh === true && at - lastAsked >= 60_000 && cache?.snapshot.message === null;
    if (!forced && cache?.clientId === cfg.clientId && cache.anchor === anchor && at < cache.until) return cache.snapshot;
    if (flight) return flight;
    flight = refresh(cfg, tokens, at, timeZone, anchor).finally(() => { flight = null; });
    return flight;
  }

  return { start, callback, snapshot };
}
