// The optional X-NavFit-Zone header: the phone's own time zone (an IANA name such as "Europe/Berlin").
// A server stays in one zone while the user travels, so "today" follows the phone when it says. When the
// header is missing or not a zone this machine knows, the process's own zone (TZ) is used.
import { localDateKey } from "@navaigate/navfit-core/health-data";

export function headerZone(request: Request): string | null {
  const raw = request.headers.get("x-navfit-zone")?.trim();
  if (!raw || raw.length > 64 || !/^[A-Za-z0-9_+\-/]+$/.test(raw)) return null;
  try {
    return new Intl.DateTimeFormat("en-CA", { timeZone: raw }).resolvedOptions().timeZone;
  } catch { return null; }
}

/** Today in the phone's zone when it sent one, else null (the caller keeps its own rule). */
export function zoneToday(request: Request, now = Date.now()): string | null {
  const zone = headerZone(request);
  if (!zone) return null;
  return new Intl.DateTimeFormat("en-CA", { year: "numeric", month: "2-digit", day: "2-digit", timeZone: zone }).format(now);
}

export { localDateKey };
