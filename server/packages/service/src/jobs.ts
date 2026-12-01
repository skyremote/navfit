// The job queue: one job per food estimate, day summary or described
// workout (addendum 1), kept in
// data/jobs.json and written through the one atomic helper. The worker leases a job for three minutes,
// runs Claude Code with no tools and posts the answer back. The answer is checked by core's rules
// (foodResult, checkSummary) before anything is stored: a bad answer is retried once with the
// reason, then the job fails. When the AI allowance is used up the job pauses until the reset time (30
// minutes when none is given) and the attempt does not count. When the sign-in has lapsed every job waits.
import { randomBytes } from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { localClock } from "@navaigate/navfit-core/food";
import { writeFileAtomicIfChanged } from "./atomic";

export type JobKind = "food" | "summary" | "workout";
export type JobState = "queued" | "leased" | "done" | "failed" | "paused";
export type FailCode = "allowance" | "signin" | "invalid" | "timeout" | "other";
export type Job = {
  id: string;
  kind: JobKind;
  /** The food entry's id or the summary's id. */
  ref: string;
  state: JobState;
  /** Tries made, not counting the ones stopped by the allowance or the sign-in. */
  attempts: number;
  /** Answers refused by the checks so far (one retry is allowed). */
  refused: number;
  /** Not before this time. */
  nextAt: string;
  leaseUntil: string | null;
  createdAt: string;
  updatedAt: string;
  /** The reason the last answer was refused, sent with the retry so the model can fix it. */
  problem: string | null;
  /** The last failure: its code and a short line. */
  error: { code: FailCode | "cancelled"; text: string } | null;
  data: Record<string, unknown>;
};
export type Thinking = { state: "ready" | "signed-out" | "allowance"; since: string; until: string | null };
type File = { version: 1; thinking: Thinking; jobs: Job[] };

export const leaseMs = 3 * 60_000;
/** Tries for timeouts and other errors before a job fails. */
export const maxAttempts = 3;
export const allowancePauseMs = 30 * 60_000;
export const signinPauseMs = 30 * 60_000;
/** Finished jobs are kept this long, for the record, then dropped. */
export const keepFinishedMs = 7 * 86_400_000;

/** What each kind of job does with an answer. The queue itself knows nothing about food or summaries. */
export type JobHandler = {
  /** The worker's input for this job (the photo as base64 for a meal). */
  input(job: Job): Record<string, unknown>;
  /**
   * Checks the answer: the value to store, the reason it was refused (retried once), or `failed`: a valid
   * answer that ends the job for good with that reason (a described workout's pictures hold no workout).
   */
  check(job: Job, output: unknown): { value: unknown } | { problem: string } | { failed: string };
  /** Stores a checked answer. */
  apply(job: Job, value: unknown): Promise<void>;
  /** The job has failed for good. */
  failed(job: Job, reason: string): Promise<void>;
  /** The job was paused by the allowance (a summary gives back its start). */
  paused?(job: Job): Promise<Job["data"] | void>;
  /** The plain words for a job that failed for good, when they differ from a meal's. */
  words?: Partial<Words>;
};
type Words = { checks: string; slow: string; other: string };

/** An error whose message is the plain sentence a failed job's record should show. */
export class PlainError extends Error {}

export const waitingForAllowance = "Waiting for the AI allowance; it retries by itself";
export const failedChecks = "The estimate did not pass its checks";
const mealWords: Words = { checks: failedChecks, slow: "The estimate took too long, three times.", other: "The estimate could not be worked out. Try again." };

const ready = (at: string): Thinking => ({ state: "ready", since: at, until: null });

export function createJobs(dataRoot: string, handlers: Partial<Record<JobKind, JobHandler>>, clock = { now: () => Date.now() }) {
  const file = path.join(dataRoot, "jobs.json");
  const iso = (t = clock.now()) => new Date(t).toISOString();

  function read(): File {
    try {
      const got = JSON.parse(fs.readFileSync(file, "utf8")) as Partial<File>;
      return { version: 1, thinking: got.thinking ?? ready(iso()), jobs: Array.isArray(got.jobs) ? got.jobs : [] };
    } catch {
      return { version: 1, thinking: ready(iso()), jobs: [] };
    }
  }
  function write(state: File) {
    const cutoff = clock.now() - keepFinishedMs;
    const jobs = state.jobs.filter((job) => !((job.state === "done" || job.state === "failed") && Date.parse(job.updatedAt) < cutoff));
    // An empty queue is not written where there was no file: a sweep on a copy of the data adds nothing.
    if (!jobs.length && state.thinking.state === "ready" && !fs.existsSync(file)) return;
    writeFileAtomicIfChanged(file, JSON.stringify({ ...state, jobs }));
  }

  let queue = Promise.resolve();
  function change<T>(work: (state: File) => T | Promise<T>): Promise<T> {
    const run = queue.then(async () => {
      const state = read();
      const value = await work(state);
      write(state);
      return value;
    });
    queue = run.then(() => undefined, () => undefined);
    return run;
  }
  function hold<T>(work: () => T | Promise<T>): Promise<T> {
    const run = queue.then(work);
    queue = run.then(() => undefined, () => undefined);
    return run;
  }

  const handler = (job: Job) => {
    const got = handlers[job.kind];
    if (!got) throw new Error(`No handler for ${job.kind} jobs.`);
    return got;
  };
  const touch = (job: Job, patch: Partial<Job>) => Object.assign(job, patch, { updatedAt: iso() });
  const words = (job: Job): Words => ({ ...mealWords, ...(handlers[job.kind]?.words ?? {}) });

  async function failForGood(job: Job, reason: string, code: FailCode) {
    touch(job, { state: "failed", leaseUntil: null, error: { code, text: reason } });
    await handler(job).failed(job, reason).catch(() => undefined);
  }

  /** Expired leases go back to the queue (or fail after the last try); paused jobs whose time has come wake. */
  async function tidy(state: File) {
    const now = clock.now();
    for (const job of state.jobs) {
      if (job.state === "leased" && job.leaseUntil && Date.parse(job.leaseUntil) <= now) {
        if (job.attempts >= maxAttempts) await failForGood(job, words(job).slow, "timeout");
        else touch(job, { state: "queued", leaseUntil: null, error: { code: "timeout", text: "The lease ran out." } });
      }
      if (job.state === "paused" && Date.parse(job.nextAt) <= now) touch(job, { state: "queued" });
    }
    if (state.thinking.state !== "ready" && state.thinking.until && Date.parse(state.thinking.until) <= now && state.thinking.state === "allowance") {
      state.thinking = ready(iso());
    }
  }

  async function enqueue(kind: JobKind, ref: string, data: Record<string, unknown>): Promise<string> {
    const id = `job_${kind}_${randomBytes(8).toString("hex")}`;
    await change((state) => {
      const at = iso();
      state.jobs.push({ id, kind, ref, state: "queued", attempts: 0, refused: 0, nextAt: at, leaseUntil: null, createdAt: at, updatedAt: at, problem: null, error: null, data });
    });
    return id;
  }

  /** The local day a job was made on (the app's zone). */
  const dayOf = (at: string | number) => localClock(new Date(at)).day;
  /** Jobs of a kind made today that count towards its day limit: all but those cancelled before they ever ran. */
  const madeToday = (jobs: Job[], kind: JobKind) => {
    const today = dayOf(clock.now());
    return jobs.filter((j) => j.kind === kind && dayOf(j.createdAt) === today && !(j.error?.code === "cancelled" && j.attempts === 0)).length;
  };

  /** Queues a job unless `perDay` of its kind were made today already: then null, and nothing is queued. */
  async function enqueueCapped(kind: JobKind, ref: string, data: Record<string, unknown>, perDay: number): Promise<string | null> {
    const id = `job_${kind}_${randomBytes(8).toString("hex")}`;
    return change((state) => {
      if (madeToday(state.jobs, kind) >= perDay) return null;
      const at = iso();
      state.jobs.push({ id, kind, ref, state: "queued", attempts: 0, refused: 0, nextAt: at, leaseUntil: null, createdAt: at, updatedAt: at, problem: null, error: null, data });
      return id;
    });
  }

  /** Cancels every job of a kind for one record that may still answer (the record changed or was withdrawn). */
  async function cancelRef(kind: JobKind, ref: string) {
    await change((state) => {
      for (const job of state.jobs) {
        if (job.kind === kind && job.ref === ref && job.state !== "done" && job.state !== "failed") touch(job, { state: "failed", leaseUntil: null, error: { code: "cancelled", text: "Cancelled." } });
      }
    });
  }

  async function cancel(id: string) {
    await change((state) => {
      const job = state.jobs.find((j) => j.id === id);
      if (job && job.state !== "done" && job.state !== "failed") touch(job, { state: "failed", leaseUntil: null, error: { code: "cancelled", text: "Cancelled." } });
    });
  }

  /** The next job for the worker, leased for three minutes, with its input; null when there is none or while signed out. */
  async function lease(): Promise<{ id: string; kind: JobKind; input: Record<string, unknown> } | null> {
    return change(async (state) => {
      await tidy(state);
      const now = clock.now();
      if (state.thinking.state === "signed-out" && (!state.thinking.until || Date.parse(state.thinking.until) > now)) return null;
      const job = state.jobs.filter((j) => j.state === "queued" && Date.parse(j.nextAt) <= now).sort((a, b) => a.createdAt.localeCompare(b.createdAt))[0];
      if (!job) return null;
      touch(job, { state: "leased", attempts: job.attempts + 1, leaseUntil: iso(now + leaseMs) });
      let input: Record<string, unknown>;
      try { input = handler(job).input(job); } catch (error) {
        // An error marked plain is already the sentence the record should show.
        const plain = error instanceof PlainError;
        await failForGood(job, (plain ? error.message : `The job's input could not be read: ${error instanceof Error ? error.message : String(error)}`).slice(0, 200), "other");
        return null;
      }
      return { id: job.id, kind: job.kind, input: { ...input, ...(job.problem ? { problem: job.problem } : {}) } };
    });
  }

  type Outcome = { status: number; body: { ok: boolean; state?: JobState; error?: string; retry?: boolean } };
  const leased = (state: File, id: string): Job | Outcome => {
    const job = state.jobs.find((j) => j.id === id);
    if (!job) return { status: 404, body: { ok: false, error: "No such job." } };
    if (job.state !== "leased") return { status: 409, body: { ok: false, error: `The job is ${job.state}, not leased.` } };
    return job;
  };

  async function refuse(job: Job, problem: string): Promise<Outcome> {
    if (job.refused < 1) {
      touch(job, { state: "queued", leaseUntil: null, refused: job.refused + 1, problem, error: { code: "invalid", text: problem.slice(0, 200) } });
      return { status: 422, body: { ok: false, state: job.state, error: problem, retry: true } };
    }
    await failForGood(job, words(job).checks, "invalid");
    return { status: 422, body: { ok: false, state: job.state, error: problem, retry: false } };
  }

  /** The worker's answer. Checked first; only a checked answer is stored. */
  async function result(id: string, output: unknown): Promise<Outcome> {
    return change(async (state) => {
      const job = leased(state, id);
      if (!("kind" in job)) return job;
      const checked = handler(job).check(job, output);
      if ("problem" in checked) return refuse(job, checked.problem);
      if ("failed" in checked) {
        await failForGood(job, checked.failed, "invalid");
        state.thinking = ready(iso());
        return { status: 200, body: { ok: true, state: job.state } };
      }
      try {
        await handler(job).apply(job, checked.value);
      } catch (error) {
        // The store refused it (a meal deleted meanwhile, or a summary already given up).
        const text = error instanceof Error ? error.message : String(error);
        touch(job, { state: "failed", leaseUntil: null, error: { code: "other", text: text.slice(0, 200) } });
        return { status: 409, body: { ok: false, state: job.state, error: text.slice(0, 200) } };
      }
      touch(job, { state: "done", leaseUntil: null, problem: null });
      state.thinking = ready(iso());
      return { status: 200, body: { ok: true, state: job.state } };
    });
  }

  /** The worker could not answer. */
  async function fail(id: string, code: FailCode, text = "", resetAt?: string): Promise<Outcome> {
    return change(async (state) => {
      const job = leased(state, id);
      if (!("kind" in job)) return job;
      const now = clock.now();
      const line = text.slice(0, 200);
      if (code === "allowance") {
        const reset = resetAt && Date.parse(resetAt) > now ? Date.parse(resetAt) : now + allowancePauseMs;
        touch(job, { state: "paused", attempts: job.attempts - 1, leaseUntil: null, nextAt: iso(reset), error: { code, text: line || "The AI allowance is used up." } });
        state.thinking = { state: "allowance", since: iso(now), until: iso(reset) };
        const data = await handler(job).paused?.(job).catch(() => undefined);
        if (data) job.data = data;
        return { status: 200, body: { ok: true, state: job.state } };
      }
      if (code === "signin") {
        touch(job, { state: "queued", attempts: job.attempts - 1, leaseUntil: null, error: { code, text: line || "Claude is signed out." } });
        state.thinking = { state: "signed-out", since: iso(now), until: iso(now + signinPauseMs) };
        return { status: 200, body: { ok: true, state: job.state } };
      }
      if (code === "invalid") return refuse(job, line || "The answer was not valid JSON for the schema.");
      if (job.attempts >= maxAttempts) {
        await failForGood(job, code === "timeout" ? words(job).slow : words(job).other, code);
        return { status: 200, body: { ok: true, state: job.state } };
      }
      touch(job, { state: "queued", leaseUntil: null, nextAt: iso(now + 30_000 * job.attempts), error: { code, text: line } });
      return { status: 200, body: { ok: true, state: job.state } };
    });
  }

  /** Expired leases and wake-ups, run by the sweep timer. */
  const sweep = () => change((state) => tidy(state));

  function status() {
    const state = read();
    const count = (s: JobState) => state.jobs.filter((j) => j.state === s).length;
    const words = state.thinking.state === "signed-out" ? "Thinking is signed out"
      : state.thinking.state === "allowance" ? waitingForAllowance : "Ready";
    return { thinking: state.thinking.state, words, until: state.thinking.until, queued: count("queued"), leased: count("leased"), paused: count("paused"), workoutsToday: madeToday(state.jobs, "workout") };
  }

  const job = (id: string) => read().jobs.find((j) => j.id === id) ?? null;
  /** For a meal past five minutes: says when its job is waiting for the allowance. */
  const waitingReason = (id: string) => (job(id)?.state === "paused" && job(id)?.error?.code === "allowance" ? waitingForAllowance : null);
  /** True while the job may still answer. */
  const alive = (id: string) => { const state = job(id)?.state; return state === "queued" || state === "leased" || state === "paused"; };
  /** True while a job of this kind for this record may still answer. */
  const aliveRef = (kind: JobKind, ref: string) => read().jobs.some((j) => j.kind === kind && j.ref === ref && (j.state === "queued" || j.state === "leased" || j.state === "paused"));

  return { file, read, enqueue, enqueueCapped, cancel, cancelRef, lease, result, fail, sweep, status, job, alive, aliveRef, waitingReason, hold };
}
export type Jobs = ReturnType<typeof createJobs>;
