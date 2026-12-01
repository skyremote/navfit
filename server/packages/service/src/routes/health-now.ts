// The phone's health/now route. An X-NavFit-Zone header, when the phone sends one, sets "today".
import type { z } from "zod";
import { localDateKey, type AppleHealthSnapshot } from "@navaigate/navfit-core/health-data";
import type { ouraSnapshotSchema } from "@navaigate/navfit-core/oura";
import type { foodNow } from "@navaigate/navfit-core/food";
import { healthNow } from "@navaigate/navfit-core/health-now";
import type { StrengthSession } from "@navaigate/navfit-core/scores";
import { summaryOut, type SummaryVersion } from "@navaigate/navfit-core/summary";
import { hasPhoneToken, type Also } from "../token";
import { zoneToday } from "../zone";

type Oura = z.infer<typeof ouraSnapshotSchema>;

const reply = (status: number, body: unknown, headers: Record<string, string> = {}) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json", "cache-control": "no-store", ...headers } });

export function createHealthNow(read: {
  oura(timeZone: string, fresh?: boolean): Promise<Oura>; apple(): AppleHealthSnapshot; food?: () => ReturnType<typeof foodNow>; tokenFile?: string; also?: Also;
  /** Every version of a day's written summary. */
  summary?: (day: string) => SummaryVersion[];
  /** NavFit's own workout minutes by day, for Strain (server-workouts.ts). */
  navfitMinutes?: () => ReadonlyMap<string, number>;
  /** Every finished NavFit session by day, for Strain t2 (navfitStrengthByDay). */
  strength?: () => ReadonlyMap<string, ReadonlyArray<StrengthSession>>;
}) {
  async function handle(request: Request): Promise<Response> {
    if (!hasPhoneToken(request, read.tokenFile, read.also)) return reply(401, { ok: false, error: "Missing or wrong token." }, { "www-authenticate": "Bearer" });
    const timeZone = Intl.DateTimeFormat().resolvedOptions().timeZone || "UTC";
    // Without the header, today is this process's own (TZ); with it, the phone's.
    const today = zoneToday(request) ?? localDateKey(Date.now());
    // NavFit still has the Watch readings when Oura cannot be reached.
    // `?fresh=1` (a pull down on the phone) asks Oura again, at most once a minute.
    const fresh = new URL(request.url).searchParams.get("fresh") === "1";
    const oura = await read.oura(timeZone, fresh).catch(() => null);
    let navfit: ReadonlyMap<string, number> = new Map();
    try { navfit = read.navfitMinutes?.() ?? navfit; } catch { /* Strain goes out from Apple Health alone */ }
    let strength: ReadonlyMap<string, ReadonlyArray<StrengthSession>> = new Map();
    try { strength = read.strength?.() ?? strength; } catch { /* Strain t2 goes out without the NavFit sessions */ }
    const now = healthNow(oura, read.apple(), today, Date.now(), navfit, strength);
    if (read.food) {
      try { now.food = read.food(); } catch { /* the scores still go out without food */ }
    }
    if (read.summary) {
      try {
        const versions = read.summary(today);
        if (versions.length) now.summary = versions.map(summaryOut);
      } catch { /* the scores still go out without the words */ }
    }
    return reply(200, now);
  }
  return { handle };
}
