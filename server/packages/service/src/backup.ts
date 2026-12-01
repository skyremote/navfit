// The export and the nightly backup: a tar of the data folder (the logs left out), taken while every store
// is held, so no write lands halfway through. Each JSON store in it is checked against its shape. The
// backup is gzipped into the backups folder as navfit-YYYY-MM-DD.tar.gz; the newest 30 are kept.
import fs from "node:fs";
import path from "node:path";
import { gzipSync } from "node:zlib";
import { z } from "zod";
import { appleHealthSnapshot } from "@navaigate/navfit-core/health-data";
import { migrateWorkouts } from "@navaigate/navfit-core/workouts";
import { writeFileAtomic } from "./atomic";
import { filesUnder, writeTar, type TarEntry } from "./tar";

const shapes: Record<string, (json: unknown) => void> = {
  "apple-health-summaries.json": (json) => { if (!appleHealthSnapshot.parse(json)) throw new Error("empty"); },
  "food-log.json": (json) => { z.object({ entries: z.array(z.looseObject({ id: z.string(), day: z.string(), state: z.string() })), settings: z.looseObject({}) }).parse(json); },
  "navfit-summaries.json": (json) => { z.object({ days: z.record(z.string(), z.array(z.looseObject({ at: z.string(), title: z.string(), text: z.string() }))), starts: z.record(z.string(), z.number()), pending: z.unknown() }).parse(json); },
  "recovery-audit.json": (json) => { z.object({ version: z.literal(1), days: z.array(z.looseObject({ day: z.string() })) }).parse(json); },
  "navfit-workouts.json": (json) => { migrateWorkouts(json); },
  "jobs.json": (json) => { z.object({ version: z.literal(1), jobs: z.array(z.looseObject({ id: z.string(), state: z.string() })) }).parse(json); },
};

export type Check = { name: string; ok: boolean; problem?: string };

/** Checks every known store in the archive's entries against its shape. */
export function checkEntries(entries: TarEntry[]): Check[] {
  const out: Check[] = [];
  for (const entry of entries) {
    const shape = shapes[entry.name];
    if (!shape) continue;
    try {
      shape(JSON.parse(entry.data.toString("utf8")));
      out.push({ name: entry.name, ok: true });
    } catch (error) {
      out.push({ name: entry.name, ok: false, problem: (error instanceof Error ? error.message : String(error)).slice(0, 200) });
    }
  }
  return out;
}

/** The data folder as entries, read while `hold` keeps every store still. Logs are left out. */
export async function snapshotData(dataRoot: string, hold: <T>(work: () => T) => Promise<T>): Promise<TarEntry[]> {
  return hold(() => filesUnder(dataRoot, ["logs"]));
}

export const exportTar = async (dataRoot: string, hold: <T>(work: () => T) => Promise<T>) => writeTar(await snapshotData(dataRoot, hold));

/** "2026-11-30" for a moment in a zone. */
export const dayIn = (time: number, zone: string) =>
  new Intl.DateTimeFormat("en-CA", { year: "numeric", month: "2-digit", day: "2-digit", timeZone: zone }).format(time);

/** The moment of `hhmm` on `day` in `zone` (the zone's offset found by two passes). */
export function zonedMoment(day: string, hhmm: string, zone: string): number {
  const wanted = Date.parse(`${day}T${hhmm}:00Z`);
  let guess = wanted;
  for (let i = 0; i < 2; i++) {
    const parts = Object.fromEntries(new Intl.DateTimeFormat("en-CA", { timeZone: zone, year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", hourCycle: "h23" })
      .formatToParts(guess).map((p) => [p.type, p.value]));
    const seen = Date.parse(`${parts.year}-${parts.month}-${parts.day}T${parts.hour}:${parts.minute}:00Z`);
    guess += wanted - seen;
  }
  return guess;
}

/** The next run of the backup after `now`. */
export function nextBackup(now: number, hhmm: string, zone: string): number {
  const today = dayIn(now, zone);
  const at = zonedMoment(today, hhmm, zone);
  if (at > now) return at;
  const tomorrow = new Date(Date.parse(today + "T12:00:00Z") + 86_400_000).toISOString().slice(0, 10);
  return zonedMoment(tomorrow, hhmm, zone);
}

export async function runBackup(options: { dataRoot: string; backupsRoot: string; zone: string; kept: number; now: number; hold: <T>(work: () => T) => Promise<T> }) {
  const entries = await snapshotData(options.dataRoot, options.hold);
  const checks = checkEntries(entries);
  const file = path.join(options.backupsRoot, `navfit-${dayIn(options.now, options.zone)}.tar.gz`);
  writeFileAtomic(file, gzipSync(writeTar(entries)));
  const dated = fs.readdirSync(options.backupsRoot).filter((name) => /^navfit-\d{4}-\d{2}-\d{2}\.tar\.gz$/.test(name)).sort();
  for (const old of dated.slice(0, Math.max(0, dated.length - options.kept))) fs.rmSync(path.join(options.backupsRoot, old), { force: true });
  return { file, files: entries.length, checks, ok: checks.every((c) => c.ok) };
}
