// The phone's health/days route. An X-NavFit-Zone header, when the phone sends one, sets "today"; the
// audit is given the Oura snapshot, so the service writes it only when Oura is ready (start-order safety).
import type { z } from "zod";
import { healthHistoryDays, localDateKey, type AppleHealthSnapshot } from "@navaigate/navfit-core/health-data";
import type { ouraSnapshotSchema } from "@navaigate/navfit-core/oura";
import { askedDays, healthDays, recoveryResults } from "@navaigate/navfit-core/health-days";
import type { LastNightResult } from "@navaigate/navfit-core/recovery";
import type { SummaryVersion } from "@navaigate/navfit-core/summary";
import type { StrengthSession } from "@navaigate/navfit-core/scores";
import { hasPhoneToken, type Also } from "../token";
import { zoneToday } from "../zone";

type Oura = z.infer<typeof ouraSnapshotSchema>;

const reply = (status: number, body: unknown, headers: Record<string, string> = {}) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json", "cache-control": "no-store", ...headers } });

export function createHealthDays(read: {
  oura(timeZone: string, fresh?: boolean): Promise<Oura>; apple(): AppleHealthSnapshot; tokenFile?: string; also?: Also;
  /** Keeps each day's v2 audit record, given the Oura snapshot the answer used (null when none). Never stops the answer. */
  audit?: (results: LastNightResult[], oura: Oura | null) => void;
  /** Every day's written summaries (server-summary.ts). */
  summaries?: () => Record<string, SummaryVersion[]>;
  /** NavFit's own workout minutes by day, for Strain (server-workouts.ts). */
  navfitMinutes?: () => ReadonlyMap<string, number>;
  /** Every finished NavFit session by day, for Strain t2 (navfitStrengthByDay). */
  strength?: () => ReadonlyMap<string, ReadonlyArray<StrengthSession>>;
}) {
  async function handle(request: Request): Promise<Response> {
    if (!hasPhoneToken(request, read.tokenFile, read.also)) return reply(401, { ok: false, error: "Missing or wrong token." }, { "www-authenticate": "Bearer" });
    const count = askedDays(request.url);
    if (count === null) return reply(400, { ok: false, error: `days must be a whole number from 1 to ${healthHistoryDays}.` });
    const timeZone = Intl.DateTimeFormat().resolvedOptions().timeZone || "UTC";
    // Without the header, today is this process's own (TZ); with it, the phone's.
    const today = zoneToday(request) ?? localDateKey(Date.now());
    // The Watch and body readings still come through when Oura cannot be reached.
    // `?fresh=1` (a pull down on the phone) asks Oura again, at most once a minute.
    const fresh = new URL(request.url).searchParams.get("fresh") === "1";
    const oura = await read.oura(timeZone, fresh).catch(() => null);
    const apple = read.apple();
    let navfit: ReadonlyMap<string, number> = new Map();
    try { navfit = read.navfitMinutes?.() ?? navfit; } catch { /* Strain goes out from Apple Health alone */ }
    let strength: ReadonlyMap<string, ReadonlyArray<StrengthSession>> = new Map();
    try { strength = read.strength?.() ?? strength; } catch { /* Strain t2 goes out without the NavFit sessions */ }
    const recovery = recoveryResults(oura, apple, navfit);
    if (read.audit) {
      try { read.audit([...recovery.lastNight.values()], oura); } catch { /* the answer still goes out */ }
    }
    let summaries: Record<string, SummaryVersion[]> = {};
    try { summaries = read.summaries?.() ?? {}; } catch { /* the scores still go out without the words */ }
    return reply(200, healthDays(oura, apple, today, count, Date.now(), recovery, summaries, navfit, strength));
  }
  return { handle };
}
