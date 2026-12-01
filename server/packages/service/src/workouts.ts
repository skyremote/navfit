// NavFit's workout store and the phone's health/workouts route. The rules are in core. The store writes
// through the one atomic helper.
import fs from "node:fs";
import path from "node:path";
import {
  carriesPictures, checkUpload, emptyWorkouts, mergeWorkouts, migrateWorkouts, NewerStoreError, picturesBodyLimit, workoutsBackupDays, workoutsBodyLimit, workoutsFeed,
  workoutsSchema, type DescribeWork, type WorkoutsState, type WorkoutsUpload,
} from "@navaigate/navfit-core/workouts";
import { localClock } from "@navaigate/navfit-core/food";
import { writeFileAtomic } from "./atomic";
import type { PictureStore } from "./pictures";
import { hasPhoneToken, type Also } from "./token";

// MARK: - The store on disk

type Log = (message: string) => void;

export function createWorkoutStore(directory: string, options: { log?: Log; now?: () => Date } = {}) {
  const file = path.join(directory, "navfit-workouts.json");
  const backups = path.join(directory, "navfit-workouts-backups");
  const log = options.log ?? ((message: string) => console.warn(message));
  const now = options.now ?? (() => new Date());

  /** The store, or an empty one when there is none yet. A file that cannot be read is moved aside, never written over. */
  function read(): WorkoutsState {
    let text: string;
    try {
      text = fs.readFileSync(file, "utf8");
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === "ENOENT") return emptyWorkouts();
      throw error;
    }
    try {
      return migrateWorkouts(JSON.parse(text));
    } catch (error) {
      if (error instanceof NewerStoreError) throw error;
      const aside = `${file}.corrupt-${now().toISOString().replace(/[:.]/g, "-")}`;
      fs.renameSync(file, aside);
      log(`NavFit workouts: ${file} could not be read (${error instanceof Error ? error.message : String(error)}). Moved aside to ${aside}; starting an empty store.`);
      return emptyWorkouts();
    }
  }

  /** Before the first write of each day, a dated copy of the store as it was. The newest 14 are kept. */
  function backup() {
    if (!fs.existsSync(file)) return;
    fs.mkdirSync(backups, { recursive: true, mode: 0o700 });
    const target = path.join(backups, `navfit-workouts-${localClock(now()).day}.json`);
    if (!fs.existsSync(target)) {
      fs.copyFileSync(file, target);
      fs.chmodSync(target, 0o600);
    }
    const dated = fs.readdirSync(backups).filter((name) => /^navfit-workouts-\d{4}-\d{2}-\d{2}\.json$/.test(name)).sort();
    for (const old of dated.slice(0, Math.max(0, dated.length - workoutsBackupDays))) fs.rmSync(path.join(backups, old), { force: true });
  }

  /** Written whole through the one atomic helper (temporary file, flushed, renamed), readable by the owner only. */
  function write(state: WorkoutsState) {
    fs.mkdirSync(directory, { recursive: true, mode: 0o700 });
    backup();
    writeFileAtomic(file, JSON.stringify(state));
  }

  /** Runs one change under a simple in-process lock, so two writes never cross. Nothing is written when nothing changed. */
  let queue = Promise.resolve();
  function change<T>(work: (state: WorkoutsState) => { state: WorkoutsState | null; value: T }): Promise<T> {
    const run = queue.then(() => {
      const { state, value } = work(read());
      if (state) write(state);
      return value;
    });
    queue = run.then(() => undefined, () => undefined);
    return run;
  }

  /** A read that never throws, for the health feeds and the card: an empty store when it cannot be read. */
  function safeRead(): WorkoutsState {
    try { return read(); } catch { return emptyWorkouts(); }
  }

  /** Holds the lock while `work` runs, without changing anything (for the nightly backup). */
  function hold<T>(work: () => T | Promise<T>): Promise<T> {
    const run = queue.then(work);
    queue = run.then(() => undefined, () => undefined);
    return run;
  }

  return { file, backups, read, safeRead, change, hold, write };
}
export type WorkoutStore = ReturnType<typeof createWorkoutStore>;

/** Takes an upload that has already been checked. The reply, and the work the queue must do for the descriptions. */
export async function mergeUpload(store: WorkoutStore, upload: WorkoutsUpload) {
  return store.change((state) => {
    const merged = mergeWorkouts(state, upload);
    const any = merged.accepted.exercises + merged.accepted.plans + merged.accepted.sessions + (merged.accepted.describe ?? 0) > 0;
    return {
      state: any ? merged.state : null,
      value: { reply: { ok: true as const, schema: workoutsSchema, rev: merged.state.rev, accepted: merged.accepted, kept: merged.kept }, work: merged.work, pictureWork: merged.pictureWork },
    };
  });
}

/** Takes an upload that has already been checked (the route's own name and answer). */
export async function uploadWorkouts(store: WorkoutStore, upload: WorkoutsUpload) {
  return (await mergeUpload(store, upload)).reply;
}

/** Starts and drops the descriptions' jobs after an upload (service/src/describe.ts). */
export type DescribeQueue = { settle(work: DescribeWork[]): Promise<void> };

// MARK: - The phone's route

const reply = (status: number, body: unknown, headers: Record<string, string> = {}) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json", "cache-control": "no-store", ...headers } });
const refuse = (status: number, error: string, headers?: Record<string, string>) => reply(status, { ok: false, error }, headers);
const tooLarge = "The upload is larger than 1 MB.";
const tooLargeWithPictures = "The upload is larger than 9 MB.";
/** A body past 1 MB may go on only when its start shows a non-empty "pictures" list (a picture request keeps its few fields first). */
const picturesStart = /"pictures"\s*:\s*\[\s*"/;

/**
 * Reads a workouts upload: at most 1,000,000 bytes, or up to 9,000,000 when the first 1,000,000 bytes
 * show a picture list (addendum 2). A body without one is cut off at 1 MB, so 9 MB are never held for a
 * request that has no right to them. The caller checks again, on the parsed upload, that a body over
 * 1 MB really is a picture request.
 */
async function readUpload(request: Request): Promise<{ text: string; large: boolean } | { refused: string }> {
  const reader = request.body?.getReader();
  const chunks: Uint8Array[] = [];
  let length = 0;
  let limit = workoutsBodyLimit;
  if (reader) {
    for (;;) {
      const part = await reader.read();
      if (part.done) break;
      chunks.push(part.value);
      length += part.value.length;
      if (length > limit) {
        if (limit === workoutsBodyLimit && picturesStart.test(Buffer.concat(chunks).subarray(0, workoutsBodyLimit).toString("utf8"))) {
          limit = picturesBodyLimit;
          if (length <= limit) continue;
        }
        await reader.cancel();
        return { refused: limit === workoutsBodyLimit ? tooLarge : tooLargeWithPictures };
      }
    }
  }
  return { text: Buffer.concat(chunks).toString("utf8"), large: length > workoutsBodyLimit };
}

async function readBounded(request: Request, limit: number): Promise<string | null> {
  const reader = request.body?.getReader();
  const chunks: Uint8Array[] = [];
  let length = 0;
  if (reader) {
    for (;;) {
      const part = await reader.read();
      if (part.done) break;
      length += part.value.length;
      if (length > limit) {
        await reader.cancel();
        return null;
      }
      chunks.push(part.value);
    }
  }
  return Buffer.concat(chunks).toString("utf8");
}

export function createWorkoutsRoute(store: WorkoutStore, tokenFile?: string, also?: Also, describe?: DescribeQueue, pictures?: PictureStore) {
  async function handle(request: Request): Promise<Response> {
    if (!hasPhoneToken(request, tokenFile, also)) return refuse(401, "Missing or wrong token.", { "www-authenticate": "Bearer" });
    try {
      if (request.method === "GET") {
        const asked = new URL(request.url).searchParams.get("after");
        if (asked !== null && asked !== "" && !/^\d{1,15}$/.test(asked)) return refuse(400, "after must be a whole number of 0 or more.");
        return reply(200, workoutsFeed(store.read(), asked ? Number(asked) : 0));
      }
      if (request.method !== "POST") return refuse(405, "Use GET or POST.");
      const declared = Number(request.headers.get("content-length"));
      // The token is checked above, before any byte of the body is read.
      if (Number.isFinite(declared) && declared > (pictures ? picturesBodyLimit : workoutsBodyLimit)) return refuse(413, pictures ? tooLargeWithPictures : tooLarge);
      const body = pictures ? await readUpload(request) : await readBounded(request, workoutsBodyLimit).then((text) => (text === null ? { refused: tooLarge } : { text, large: false }));
      if ("refused" in body) return refuse(413, body.refused);
      let json: unknown;
      try { json = JSON.parse(body.text); } catch { return refuse(400, "The upload is not valid JSON."); }
      const checked = checkUpload(json);
      if ("error" in checked) return refuse(400, checked.error);
      const withPictures = checked.upload.describe?.some(carriesPictures) ?? false;
      // Only a request with pictures may be larger than 1 MB.
      if (body.large && !withPictures) return refuse(413, tooLarge);
      if (checked.upload.describe?.length && !describe) return refuse(400, "This service does not work out described workouts.");
      if (withPictures && !pictures) return refuse(400, "This service does not keep pictures.");
      const merged = await mergeUpload(store, checked.upload);
      // The picture files follow the stored record: written (replacing any before), or deleted. Then the jobs start.
      for (const item of merged.pictureWork) {
        if (item.action === "write") pictures!.write(item.id, item.pictures);
        else pictures?.remove(item.id);
      }
      // The descriptions are stored first; their jobs start here. A job that cannot start is told on the
      // description itself (failed, with a reason), never by refusing the upload that stored it.
      if (merged.work.length && describe) await describe.settle(merged.work).catch(() => undefined);
      return reply(200, merged.reply);
    } catch {
      return refuse(500, "The workout store could not be read or saved.");
    }
  }
  return { handle };
}
