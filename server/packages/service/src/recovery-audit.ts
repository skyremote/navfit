// The NavFit recovery audit: one record a day of everything that went into the v2 number (version,
// weights, each input's z and d, the inputs present, the baseline sizes, the centred and display
// values). The later tuning reads this file; nothing here changes the score. Owner-only, the newest
// 400 days. It writes through the one atomic helper and has no default file.
import fs from "node:fs";
import { auditRecord, type LastNightResult } from "@navaigate/navfit-core/recovery";
import { writeFileAtomic } from "./atomic";

const keepDays = 400;

type Record = ReturnType<typeof auditRecord> & { recordedAt: string };

export function readAudit(file: string): Record[] {
  try {
    const parsed = JSON.parse(fs.readFileSync(file, "utf8")) as { days?: Record[] };
    return Array.isArray(parsed.days) ? parsed.days : [];
  } catch { return []; }
}

/** True when `next` holds only some of the inputs `had` held, and none it did not. */
function fewerInputs(next: readonly string[], had: readonly string[] | undefined) {
  if (!Array.isArray(had)) return false;
  return next.length < had.length && next.every((signal) => had.includes(signal));
}

/** Lays today's records over the kept ones by day, and writes the file only when something changed. */
export function writeAudit(results: LastNightResult[], file: string, now = Date.now()) {
  const kept = new Map(readAudit(file).map((row) => [row.day, row]));
  let changed = false;
  for (const result of results) {
    const next = auditRecord(result);
    const had = kept.get(result.day);
    if (had) {
      const { recordedAt: _, ...rest } = had;
      if (JSON.stringify(rest) === JSON.stringify(next)) continue;
      // Never a record with fewer inputs over a kept one (a start without Oura would lay
      // Watch-only records over every day and the file would shrink). The fuller record stays.
      if (fewerInputs(next.present, had.present)) continue;
    }
    kept.set(result.day, { ...next, recordedAt: new Date(now).toISOString() });
    changed = true;
  }
  if (!changed) return false;
  const days = [...kept.values()].sort((a, b) => a.day.localeCompare(b.day)).slice(-keepDays);
  writeFileAtomic(file, JSON.stringify({ version: 1, days }));
  return true;
}
