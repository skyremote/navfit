// The upload's merge rule.
import { healthHistoryDays, type AppleHealthDay } from "./health-data";

export const healthIngestPath = "/health/ingest";
export const healthIngestLimit = 1_000_000;

/**
 * Readings from an upload are laid over what is saved, measure by measure. A reading in the
 * upload replaces the saved one; a gap in the upload leaves the saved reading alone. Two phones
 * can therefore both upload: one whose Apple Health is still catching up cannot wipe what the
 * other sent. Every other saved day stays, and the newest 365 days are kept.
 */
export function mergeHealthDays(saved: AppleHealthDay[], incoming: AppleHealthDay[]) {
  const byDay = new Map(saved.map((row) => [row.day, row]));
  for (const row of incoming) {
    const had = byDay.get(row.day);
    if (!had) {
      byDay.set(row.day, row);
      continue;
    }
    const next = { ...had } as Record<string, unknown>;
    for (const [key, value] of Object.entries(row)) if (value !== null && value !== undefined) next[key] = value;
    byDay.set(row.day, next as AppleHealthDay);
  }
  return [...byDay.values()].sort((a, b) => a.day.localeCompare(b.day)).slice(-healthHistoryDays);
}
