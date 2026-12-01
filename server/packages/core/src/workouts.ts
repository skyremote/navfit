// NavFit's workout rules: the contract's shapes (schema 1), the upload check, the merge, the feed, the session sums, the Strain rule and the file
// migrations. Pure: no files, no network. The store and the route are in the service.
import { z } from "zod";
import { localClock } from "./food";

export const workoutsPath = "/health/workouts";
export const workoutsSchema = 1;
export const workoutsBodyLimit = 1_000_000;
/** The version of the file on disk. Raise it with a step in `migrations` when the file's layout changes. Version 2 adds `descriptions`. */
export const workoutsStoreVersion = 2;
/** Addendum 1 (describe a past workout): at most this many descriptions in one upload, each 1 to 2,000 characters. */
export const describePerUpload = 5;
export const describeTextLimit = 2000;
/** Addendum 2 (pictures): 1 to 6 JPEGs per description, each at most 1 MiB decoded, in a request of its own of at most 9,000,000 bytes. */
export const picturesPerDescription = 6;
export const pictureByteLimit = 1_048_576;
export const picturesBodyLimit = 9_000_000;
export const pictureSources = ["photos", "camera", "pdf", "file", "shared"] as const;
export const workoutsBackupDays = 14;

// MARK: - Shapes (the contract, schema 1)

const id = z.string().regex(/^[A-Za-z0-9][A-Za-z0-9._:-]{0,99}$/, "must be a UUID-like id");
const when = z.iso.datetime({ offset: true });
const text = (max: number) => z.string().trim().min(1).max(max);
const note = z.string().max(2000).nullish();
const kg = z.number().finite().min(0).max(1000);
const count = z.number().int().min(0).max(10_000);
const seconds = z.number().finite().min(0).max(86_400);
const by = z.enum(["user", "trainer", "agent"]);
export const equipments = ["barbell", "dumbbell", "machine", "cable", "bodyweight", "band", "kettlebell", "other"] as const;
export const muscles = ["chest", "back", "shoulders", "biceps", "triceps", "forearms", "core", "glutes", "quads", "hamstrings", "calves", "full"] as const;
const equipment = z.enum(equipments);
const muscle = z.enum(muscles);
const setKind = z.enum(["warmup", "work"]);

/** Every record: an id, when it last changed and who changed it. `deleted: true` is a tombstone. */
const base = { id, updatedAt: when, by, deleted: z.boolean().optional(), rev: z.unknown().optional() };
/** A tombstone needs only the base fields, so one deleted record can never block a whole upload. */
const tombstone = z.looseObject({ ...base, deleted: z.literal(true) });

export const exerciseRecord = z.looseObject({
  ...base, name: text(120), equipment, primary: z.array(muscle).max(12), secondary: z.array(muscle).max(12),
  kind: z.enum(["weight_reps", "reps", "duration"]), custom: z.literal(true),
});
export const planRecord = z.looseObject({
  ...base, name: text(120), note,
  items: z.array(z.looseObject({
    id, exerciseId: id, exerciseName: text(120), supersetGroup: z.string().max(20).nullish(), note,
    sets: z.array(z.looseObject({ kind: setKind, kg: kg.nullish(), reps: count.nullish(), seconds: seconds.nullish(), restSeconds: seconds })).max(100),
  })).max(200),
});
export const sessionRecord = z.looseObject({
  ...base, planId: id.nullish(), name: text(120), startedAt: when, endedAt: when.nullish(),
  effort: z.number().int().min(1).max(10).nullish(), note, device: z.enum(["iphone", "watch"]),
  healthWorkoutId: z.string().max(100).nullish(), avgHeartRate: z.number().finite().min(0).max(300).nullish(),
  energyKcal: z.number().finite().min(0).max(20_000).nullish(),
  items: z.array(z.looseObject({
    id, exerciseId: id, exerciseName: text(120), equipment, supersetGroup: z.string().max(20).nullish(), note,
    sets: z.array(z.looseObject({
      id, kind: setKind, plannedKg: kg.nullish(), plannedReps: count.nullish(), plannedSeconds: seconds.nullish(),
      plannedRestSeconds: seconds.nullish(), kg: kg.nullish(), reps: count.nullish(), seconds: seconds.nullish(),
      startedAt: when.nullish(), endedAt: when.nullish(), restTakenSeconds: seconds.nullish(), done: z.boolean(),
    })).max(100),
  })).max(200),
});

/**
 * A description of a workout already done, in the user's own words (addendum 1). The words are data for the
 * worker, never an instruction. `state`, `reason` and `result` belong to the server: sent back by a client
 * they are ignored, never stored.
 */
export const describeRecord = z.looseObject({
  ...base, text: text(describeTextLimit), startedAt: when, endedAt: when.nullish(), name: text(120).nullish(),
  activity: z.string().max(100).nullish(), healthWorkoutId: z.string().max(100).nullish(),
  pictures: z.array(z.string(), "must be a list of JPEG pictures as base64").max(picturesPerDescription, `holds at most ${picturesPerDescription} pictures`).optional(),
  pictureFrom: z.enum(pictureSources).nullish(),
}).refine((r) => !r.endedAt || Date.parse(r.endedAt) >= Date.parse(r.startedAt), { message: "endedAt must not be before startedAt", path: ["endedAt"] });

const anyRecord = z.looseObject({});
const uploadShape = z.looseObject({
  schema: z.literal(workoutsSchema),
  exercises: z.array(anyRecord).max(5000).default([]),
  plans: z.array(anyRecord).max(5000).default([]),
  sessions: z.array(anyRecord).max(5000).default([]),
  describe: z.array(anyRecord).max(describePerUpload, `holds at most ${describePerUpload} descriptions`).optional(),
});
const recordShapes: Record<"exercises" | "plans" | "sessions" | "describe", z.ZodType> = { exercises: exerciseRecord, plans: planRecord, sessions: sessionRecord, describe: describeRecord };
/** `describe` is there only when the upload carried it, so an old client's reply stays exactly as it was. */
export type WorkoutsUpload = Record<"exercises" | "plans" | "sessions", Array<Record<string, unknown>>> & { describe?: Array<Record<string, unknown>> };

/**
 * Checks an upload against the contract. Each record is checked against its own kind, or as a
 * tombstone when it says `deleted: true`. Returns the records exactly as sent, or the first problem.
 */
/** The base64 of a picture without the one tolerated "data:" prefix and without line breaks. */
export const pictureBase64 = (picture: string) => picture.replace(/^data:image\/jpe?g;base64,/i, "").replace(/[\r\n]/g, "");

/** Why a picture is refused (a plain sentence), or null: valid base64, at most 1 MiB decoded, a JPEG (FF D8 FF). */
export function pictureProblem(picture: string, position: number): string | null {
  const data = pictureBase64(picture);
  const label = `Picture ${position}`;
  if (!data.length || data.length % 4 !== 0 || !/^[A-Za-z0-9+/]+={0,2}$/.test(data)) return `${label} is not valid base64.`;
  const bytes = (data.length / 4) * 3 - (data.endsWith("==") ? 2 : data.endsWith("=") ? 1 : 0);
  if (bytes > pictureByteLimit) return `${label} is larger than 1 MB (${pictureByteLimit.toLocaleString("en-GB")} bytes) once decoded.`;
  const head = atob(data.slice(0, 4));
  if (head.length < 3 || head.charCodeAt(0) !== 0xff || head.charCodeAt(1) !== 0xd8 || head.charCodeAt(2) !== 0xff) return `${label} is not a JPEG.`;
  return null;
}

/** True when a describe entry carries at least one picture (and is not a tombstone). */
export const carriesPictures = (record: unknown) => {
  const r = record as { pictures?: unknown; deleted?: unknown } | null;
  return !!r && r.deleted !== true && Array.isArray(r.pictures) && r.pictures.length > 0;
};

export function checkUpload(json: unknown): { upload: WorkoutsUpload } | { error: string } {
  const say = (issue: z.core.$ZodIssue | undefined, prefix: Array<string | number> = []) =>
    `The upload does not match: ${[...prefix, ...(issue?.path ?? [])].join(".") || "body"} ${issue?.message ?? ""}`.trim().slice(0, 300);
  const top = uploadShape.safeParse(json);
  if (!top.success) return { error: say(top.error.issues[0]) };
  for (const kind of ["exercises", "plans", "sessions", "describe"] as const) {
    for (const [i, record] of (top.data[kind] ?? []).entries()) {
      const shape = (record as { deleted?: unknown }).deleted === true ? tombstone : recordShapes[kind];
      const got = shape.safeParse(record);
      if (!got.success) return { error: say(got.error.issues[0], [kind, i]) };
      if (kind === "describe" && carriesPictures(record)) {
        for (const [n, picture] of ((record as { pictures: string[] }).pictures).entries()) {
          const problem = pictureProblem(picture, n + 1);
          if (problem) return { error: `The upload does not match: describe.${i}: ${problem}` };
        }
      }
    }
  }
  // A description with pictures travels in a request of its own (addendum 2), so a large upload never
  // holds the normal workout sync behind it.
  const describe = top.data.describe ?? [];
  if (describe.some(carriesPictures) && (describe.length !== 1 || top.data.exercises.length || top.data.plans.length || top.data.sessions.length)) {
    return { error: "A description with pictures must be sent in a request of its own: that one description, and no exercises, plans or sessions." };
  }
  return { upload: { exercises: top.data.exercises, plans: top.data.plans, sessions: top.data.sessions, ...(top.data.describe ? { describe: top.data.describe } : {}) } };
}

/** A record as stored: exactly what the phone sent (unknown fields too), plus the server's `rev`. */
export type StoredRecord = Record<string, unknown> & { id: string; updatedAt: string; rev: number; deleted?: boolean };
export type Kind = "exercises" | "plans" | "sessions";
export const kinds: readonly Kind[] = ["exercises", "plans", "sessions"];
export type DescribeState = "working" | "ready" | "failed";
/** A description as stored and as sent: `id` and `rev` first, the client's fields, then the server's `state`, `reason` and `result`. */
export type StoredDescription = StoredRecord & { text?: string; startedAt?: string; endedAt?: string | null; name?: string | null; activity?: string | null; state: DescribeState; reason?: string; result?: unknown };
export type WorkoutsState = { version: number; rev: number } & Record<Kind, Record<string, StoredRecord>> & { descriptions: Record<string, StoredDescription> };
export const emptyWorkouts = (): WorkoutsState => ({ version: workoutsStoreVersion, rev: 0, exercises: {}, plans: {}, sessions: {}, descriptions: {} });

// MARK: - The merge

/** What the queue must do after a merge: start a new answer for a description, or drop the job of one withdrawn. */
export type DescribeWork = { id: string; action: "start" | "cancel"; basis: string; input: Record<string, unknown> };
export const withdrawnReason = "Withdrawn.";
const ownedByMac = ["rev", "state", "reason", "result", "pictures", "pictureCount", "picturesAt"] as const;

/**
 * What the answer depends on: a new answer is needed when any of these change. With pictures, the set of
 * pictures too: their number and when they were sent (`picturesAt`, kept by the server, never in the feed).
 */
export function describeBasis(record: Record<string, unknown>): string {
  const pick = (key: string) => (typeof record[key] === "string" ? record[key] : null);
  const base = [pick("text"), pick("startedAt"), pick("endedAt"), pick("activity"), pick("name")];
  const count = typeof record.pictureCount === "number" && record.pictureCount > 0 ? record.pictureCount : 0;
  return JSON.stringify(count ? [...base, count, pick("picturesAt")] : base);
}
/** The number of pictures a stored description has (0 when none). */
export const pictureCountOf = (record: Record<string, unknown> | undefined) => (record && typeof record.pictureCount === "number" && record.pictureCount > 0 ? record.pictureCount : 0);

/** The worker's input for a description: the words, the activity, the times and the length in minutes. */
export function describeInput(record: Record<string, unknown>): Record<string, unknown> {
  const start = typeof record.startedAt === "string" ? Date.parse(record.startedAt) : NaN;
  const end = typeof record.endedAt === "string" ? Date.parse(record.endedAt) : NaN;
  const minutes = Number.isFinite(start) && Number.isFinite(end) && end >= start ? Math.round((end - start) / 60_000) : null;
  const pictures = pictureCountOf(record);
  return { text: record.text, name: record.name ?? null, activity: record.activity ?? null, startedAt: record.startedAt, endedAt: record.endedAt ?? null, minutes, ...(pictures ? { pictures, picturesAt: record.picturesAt ?? null } : {}) };
}

/** The pictures a stored description has: how many, and the updatedAt of the post that sent them. */
type PictureSet = { count: number; at: string | null } | null;
/**
 * A description laid out for storing: id and rev first, then the client's fields, then the server's
 * (`pictureCount` and `picturesAt` when it has pictures, then `state`, `reason`, `result`). Picture bytes
 * are never stored here: they are files of their own (service/src/pictures.ts).
 */
function described(record: Record<string, unknown>, rev: number, mac: { state: DescribeState; reason?: string; result?: unknown; pictures?: PictureSet }): StoredDescription {
  const { id, ...rest } = record as Record<string, unknown> & { id: string };
  for (const key of ownedByMac) delete rest[key];
  const pictures = mac.pictures && mac.pictures.count > 0 ? { pictureCount: mac.pictures.count, picturesAt: mac.pictures.at } : {};
  return { id, rev, ...rest, ...pictures, state: mac.state, ...(mac.reason !== undefined ? { reason: mac.reason } : {}), ...(mac.result !== undefined ? { result: mac.result } : {}) } as StoredDescription;
}
const pictureSetOf = (record: Record<string, unknown> | undefined): PictureSet => {
  const count = pictureCountOf(record);
  return count ? { count, at: typeof record!.picturesAt === "string" ? record!.picturesAt : null } : null;
};

/** What must happen to a description's picture files after a merge: write the new set, or delete them. */
export type PictureWork = { id: string; action: "write"; pictures: string[] } | { id: string; action: "delete" };

/**
 * Lays an upload over the store, record by record: a record is stored when its id is new or its
 * `updatedAt` is later than the stored one; otherwise the stored record stays and its id goes in
 * `kept`. A record missing from an upload is never removed, and a tombstone is a record like any
 * other. Each stored record gets the next revision number, in the order exercises, plans, sessions,
 * descriptions. A stored description whose words, times, activity or name changed (or one that had
 * failed, or was withdrawn) is "working" again and asks for a new answer; one that only changed
 * elsewhere keeps its state and answer. A withdrawn description drops its job.
 */
export function mergeWorkouts(state: WorkoutsState, upload: Record<Kind, Array<Record<string, unknown>>> & { describe?: Array<Record<string, unknown>> }) {
  const next: WorkoutsState = { ...state, exercises: { ...state.exercises }, plans: { ...state.plans }, sessions: { ...state.sessions }, descriptions: { ...(state.descriptions ?? {}) } };
  const accepted: Record<Kind, number> & { describe?: number } = { exercises: 0, plans: 0, sessions: 0 };
  const kept = new Set<string>();
  const work: DescribeWork[] = [];
  for (const kind of kinds) {
    for (const raw of upload[kind] ?? []) {
      const { rev: _phoneRev, ...record } = raw as Record<string, unknown> & { id: string; updatedAt: string };
      const had = next[kind][record.id];
      if (had && !(Date.parse(record.updatedAt) > Date.parse(had.updatedAt))) {
        kept.add(record.id);
        continue;
      }
      next.rev += 1;
      next[kind][record.id] = { ...record, rev: next.rev } as StoredRecord;
      accepted[kind] += 1;
    }
  }
  const pictureWork: PictureWork[] = [];
  if (upload.describe) {
    accepted.describe = 0;
    for (const raw of upload.describe) {
      const { pictures, ...record } = raw as Record<string, unknown> & { id: string; updatedAt: string; pictures?: unknown };
      const had = next.descriptions[record.id];
      if (had && !(Date.parse(record.updatedAt) > Date.parse(had.updatedAt))) {
        kept.add(record.id);
        continue;
      }
      next.rev += 1;
      // The four re-post cases of addendum 2: no "pictures" keeps the stored ones; a list replaces them;
      // an empty list removes them; a tombstone deletes them.
      const hadSet = had && had.deleted !== true ? pictureSetOf(had) : null;
      let set: PictureSet = hadSet;
      if (record.deleted === true) {
        set = null;
        pictureWork.push({ id: record.id, action: "delete" });
      } else if (Array.isArray(pictures) && pictures.length > 0) {
        set = { count: pictures.length, at: record.updatedAt };
        pictureWork.push({ id: record.id, action: "write", pictures: pictures as string[] });
      } else if (Array.isArray(pictures)) {
        set = null;
        pictureWork.push({ id: record.id, action: "delete" });
      }
      const withSet = { ...record, pictureCount: set?.count, picturesAt: set?.at } as Record<string, unknown>;
      const basis = describeBasis(withSet);
      if (record.deleted === true) {
        next.descriptions[record.id] = described(record, next.rev, { state: "failed", reason: withdrawnReason });
        work.push({ id: record.id, action: "cancel", basis, input: {} });
      } else if (had && had.deleted !== true && had.state !== "failed" && describeBasis(had) === basis) {
        next.descriptions[record.id] = described(record, next.rev, { state: had.state, reason: had.reason, result: had.result, pictures: set });
      } else {
        next.descriptions[record.id] = described(record, next.rev, { state: "working", pictures: set });
        work.push({ id: record.id, action: "start", basis, input: describeInput(withSet) });
      }
      accepted.describe += 1;
    }
  }
  return { state: next, accepted, kept: [...kept], work, pictureWork };
}

/**
 * Sets a description's state after the worker (ready with its result, or failed with a plain reason),
 * with the next revision so a client polling from its cursor sees it. Nothing changes (null) when the
 * description is gone, withdrawn, or no longer has the words the answer was for.
 */
export function settleDescription(state: WorkoutsState, id: string, basis: string, outcome: { state: DescribeState; reason?: string; result?: unknown }): WorkoutsState | null {
  const had = state.descriptions?.[id];
  if (!had || had.deleted === true || describeBasis(had) !== basis) return null;
  if (had.state === outcome.state && had.reason === outcome.reason && JSON.stringify(had.result) === JSON.stringify(outcome.result)) return null;
  const rev = state.rev + 1;
  const { rev: _old, state: _s, reason: _r, result: _x, ...rest } = had;
  return { ...state, rev, descriptions: { ...state.descriptions, [id]: described(rest, rev, { ...outcome, pictures: pictureSetOf(had) }) } };
}

/**
 * Every record whose rev is greater than `after`, oldest first, tombstones included. `descriptions` is
 * there only when one is newer than `after`, so a client that never used them sees the reply it always had.
 */
export function workoutsFeed(state: WorkoutsState, after = 0) {
  const pick = <T extends StoredRecord>(records: Record<string, T>) => Object.values(records).filter((r) => r.rev > after).sort((a, b) => a.rev - b.rev);
  // `picturesAt` is the server's own: the feed carries `pictureCount` only, never picture bytes or file names.
  const descriptions = pick(state.descriptions ?? {}).map(({ picturesAt: _at, ...rest }) => rest);
  return {
    ok: true as const, schema: workoutsSchema, rev: state.rev, exercises: pick(state.exercises), plans: pick(state.plans), sessions: pick(state.sessions),
    ...(descriptions.length ? { descriptions } : {}),
  };
}

/** The descriptions of a day (started or last changed on it) still working or failed, for the card ("working it out"). */
export function openDescriptions(state: WorkoutsState, day: string, zone?: string) {
  return Object.values(state.descriptions ?? {})
    .filter((d) => d.deleted !== true && (d.state === "working" || d.state === "failed") && typeof d.startedAt === "string")
    .filter((d) => sessionDay(d.startedAt!, zone) === day || sessionDay(d.updatedAt, zone) === day)
    .sort((a, b) => a.rev - b.rev)
    .map((d) => ({ id: d.id, name: typeof d.name === "string" ? d.name : typeof d.activity === "string" ? d.activity : "Workout", startedAt: d.startedAt!, state: d.state, reason: d.reason ?? null }));
}

// MARK: - Reading a session

type SetLike = { kind?: string; kg?: number | null; reps?: number | null; done?: boolean };
type SessionLike = StoredRecord & { name?: string; startedAt?: string; endedAt?: string | null; effort?: number | null; healthWorkoutId?: string | null; items?: Array<{ sets?: SetLike[] }> };

/** The local day a session started on: at the offset it was written with, or this server's zone for "Z". */
export function sessionDay(startedAt: string, zone?: string): string {
  const hit = /([+-])(\d{2}):?(\d{2})$/.exec(startedAt);
  const offset = hit ? (hit[1] === "-" ? -1 : 1) * (Number(hit[2]) * 60 + Number(hit[3])) : undefined;
  return localClock(new Date(startedAt), offset, zone).day;
}

/** Length in minutes (end minus start), or null while it is still running. */
export function sessionMinutes(session: SessionLike): number | null {
  if (!session.endedAt || !session.startedAt) return null;
  const length = (Date.parse(session.endedAt) - Date.parse(session.startedAt)) / 60_000;
  return Number.isFinite(length) && length > 0 ? length : 0;
}

/** Sets ticked done, and the total weight lifted: kg times reps over every ticked set. */
export function sessionTotals(session: SessionLike) {
  const sets = (session.items ?? []).flatMap((item) => item.sets ?? []).filter((set) => set.done === true);
  const weight = sets.reduce((sum, set) => sum + (typeof set.kg === "number" && typeof set.reps === "number" ? set.kg * set.reps : 0), 0);
  return { sets: sets.length, kg: Math.round(weight * 10) / 10 };
}

/**
 * The Strain rule: a finished session without `healthWorkoutId` adds its length in minutes to the
 * day it started on. A session with one never adds (Apple Health already counts that workout), so a
 * session the phone matches later stops adding. Tombstones never add.
 */
export function navfitMinutesByDay(state: WorkoutsState, zone?: string): Map<string, number> {
  const out = new Map<string, number>();
  for (const session of Object.values(state.sessions) as SessionLike[]) {
    if (session.deleted === true || session.healthWorkoutId) continue;
    const minutes = sessionMinutes(session);
    if (!minutes || !session.startedAt) continue;
    const day = sessionDay(session.startedAt, zone);
    out.set(day, (out.get(day) ?? 0) + minutes);
  }
  for (const [day, minutes] of out) out.set(day, Math.round(minutes));
  return out;
}

/**
 * Strain t2's strength part (navfit-scores.ts): every finished NavFit session that is not a tombstone, on
 * the day it started, with its minutes and the user's effort (1 to 10, null when not given). Matched sessions
 * count too: the Watch's heart rate already holds their minutes, the strength part adds the muscular work.
 */
export function navfitStrengthByDay(state: WorkoutsState, zone?: string): Map<string, Array<{ m: number; e: number | null }>> {
  const out = new Map<string, Array<{ m: number; e: number | null }>>();
  for (const session of Object.values(state.sessions) as SessionLike[]) {
    if (session.deleted === true || !session.startedAt) continue;
    const minutes = sessionMinutes(session);
    if (!minutes) continue;
    const day = sessionDay(session.startedAt, zone);
    out.set(day, [...(out.get(day) ?? []), { m: Math.round(minutes), e: typeof session.effort === "number" ? session.effort : null }]);
  }
  return out;
}

export { withNavfitMinutes } from "./health-view";

export type SessionLine = { id: string; day: string; name: string; sets: number; kg: number; effort: number | null; minutes: number | null; running: boolean; matched: boolean };

/** The sessions that are not deleted, newest first, as plain lines. */
export function sessionLines(state: WorkoutsState, zone?: string): SessionLine[] {
  return (Object.values(state.sessions) as SessionLike[])
    .filter((s) => s.deleted !== true && typeof s.startedAt === "string")
    .sort((a, b) => Date.parse(b.startedAt!) - Date.parse(a.startedAt!))
    .map((s) => {
      const minutes = sessionMinutes(s);
      return {
        id: s.id, day: sessionDay(s.startedAt!, zone), name: typeof s.name === "string" ? s.name : "Workout", ...sessionTotals(s),
        effort: typeof s.effort === "number" ? s.effort : null, minutes: minutes === null ? null : Math.round(minutes),
        running: minutes === null, matched: Boolean(s.healthWorkoutId),
      };
    });
}

const whole = new Intl.NumberFormat("en-GB", { maximumFractionDigits: 1 });

/** What the day summary is given (server-summary.ts): minutes by day for Strain, and today's finished sessions as lines. */
export function navfitDay(state: WorkoutsState, today: string, zone?: string) {
  const sessions = sessionLines(state, zone).filter((line) => line.day === today && !line.running).reverse().map(summaryLine);
  return { minutes: navfitMinutesByDay(state, zone), sessions, strength: navfitStrengthByDay(state, zone) };
}
/** "Chest and triceps: 4 sets, 1,360 kg in total, effort 7 of 10": for the day summary. */
export const summaryLine = (line: SessionLine) =>
  `${line.name}: ${line.sets} set${line.sets === 1 ? "" : "s"}, ${whole.format(line.kg)} kg in total${line.effort === null ? "" : `, effort ${line.effort} of 10`}`;

// MARK: - Migration

/**
 * One step per old file version, each turning version n into n + 1. Version 0 is a file without a
 * version number that holds plain lists of records; version 1 keeps each kind by id; version 2 adds the
 * descriptions (addendum 1), kept by id like the rest. A version 1 file loads unchanged otherwise.
 */
export const migrations: Record<number, (old: Record<string, unknown>) => Record<string, unknown>> = {
  0: (old) => {
    const byId = (list: unknown) => Object.fromEntries((Array.isArray(list) ? list : []).filter((r) => r && typeof r === "object" && typeof (r as { id?: unknown }).id === "string").map((r) => [(r as { id: string }).id, r]));
    const out: Record<string, unknown> = { ...old, version: 1, exercises: byId(old.exercises), plans: byId(old.plans), sessions: byId(old.sessions) };
    const revs = kinds.flatMap((kind) => Object.values(out[kind] as Record<string, { rev?: unknown }>).map((r) => (typeof r.rev === "number" ? r.rev : 0)));
    out.rev = Math.max(typeof old.rev === "number" ? old.rev : 0, 0, ...revs);
    return out;
  },
  1: (old) => {
    const kept = old.descriptions && typeof old.descriptions === "object" && !Array.isArray(old.descriptions) ? old.descriptions : {};
    return { ...old, version: 2, descriptions: kept };
  },
};

const storedShape = z.looseObject({ id: z.string().min(1), updatedAt: z.string(), rev: z.number().int().min(1) });
const fileShape = z.looseObject({
  version: z.literal(workoutsStoreVersion), rev: z.number().int().min(0),
  exercises: z.record(z.string(), storedShape), plans: z.record(z.string(), storedShape), sessions: z.record(z.string(), storedShape),
  descriptions: z.record(z.string(), storedShape),
});

export class NewerStoreError extends Error {}

/** Brings a parsed file up to the current version. Throws NewerStoreError for a file from a newer version, and a plain Error for a file that does not match. */
export function migrateWorkouts(raw: unknown): WorkoutsState {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) throw new Error("The store is not a JSON object.");
  let file = raw as Record<string, unknown>;
  let version = file.version === undefined ? 0 : file.version;
  if (typeof version !== "number" || !Number.isInteger(version) || version < 0) throw new Error("The store has no valid version.");
  if (version > workoutsStoreVersion) throw new NewerStoreError(`The workout store is version ${version}; this version knows up to ${workoutsStoreVersion}. It is left as it is.`);
  while (version < workoutsStoreVersion) {
    const step = migrations[version];
    if (!step) throw new Error(`No migration from store version ${version}.`);
    file = step(file);
    version += 1;
  }
  const parsed = fileShape.safeParse(file);
  if (!parsed.success) throw new Error("The store does not match: " + (parsed.error.issues[0]?.path.join(".") || "root") + " " + (parsed.error.issues[0]?.message ?? ""));
  return file as unknown as WorkoutsState;
}

// MARK: - The read-only card's workout lines

const dayName = new Intl.DateTimeFormat("en-GB", { weekday: "short", day: "numeric", month: "short", timeZone: "UTC" });
/** "Sun 29 Nov" for a day key. */
export const shortDay = (day: string) => dayName.format(Date.parse(day + "T00:00:00Z"));

/** The last three sessions for the Health card. */
export function cardSessions(state: WorkoutsState, zone?: string) {
  return sessionLines(state, zone).slice(0, 3).map((line) => ({ ...line, label: shortDay(line.day) }));
}
export type CardSession = ReturnType<typeof cardSessions>[number];
