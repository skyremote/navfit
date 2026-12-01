// Describe a past workout (contract addendum 1) in the service: the descriptions live in the workouts
// store; each new or changed one becomes a "workout" job in the same queue as meals and summaries, leased
// by the same worker. The answer is checked (core/describe.ts) before it is stored; the description's
// state (working, ready, failed) changes with a new revision, so the phone sees it from its cursor.
import { checkPicturesAnswer, checkWorkoutAnswer, dayLimitReason, describeDayLimit, failedChecksReason, picturesGoneReason } from "@navaigate/navfit-core/describe";
import { describeBasis, describeInput, settleDescription, type DescribeState, type DescribeWork } from "@navaigate/navfit-core/workouts";
import { PlainError, waitingForAllowance, type JobHandler, type Jobs } from "./jobs";
import type { PictureStore } from "./pictures";
import type { DescribeQueue, WorkoutStore } from "./workouts";

export function createDescribe(store: WorkoutStore, jobs: Jobs, pictures?: PictureStore): DescribeQueue & { handler: JobHandler; reconcile(): Promise<number> } {
  /** Sets a description's state when it still has the words the job was for. True when it changed. */
  const mark = (id: string, basis: string, outcome: { state: DescribeState; reason?: string; result?: unknown }) =>
    store.change((state) => {
      const next = settleDescription(state, id, basis, outcome);
      return { state: next, value: next !== null };
    });

  // Uploads and the sweep's check run one at a time, so a description never gets two jobs.
  let serial = Promise.resolve();
  const inTurn = <T>(work: () => Promise<T>): Promise<T> => {
    const run = serial.then(work);
    serial = run.then(() => undefined, () => undefined);
    return run;
  };

  async function start(item: DescribeWork) {
    await jobs.cancelRef("workout", item.id);
    if (item.action !== "start") return;
    // A "Try again" after the 7-day sweep: the pictures are gone, so no job starts.
    const count = typeof item.input.pictures === "number" ? item.input.pictures : 0;
    if (count && !pictures?.has(item.id, count)) {
      await mark(item.id, item.basis, { state: "failed", reason: picturesGoneReason });
      return;
    }
    const id = await jobs.enqueueCapped("workout", item.id, { ...item.input, basis: item.basis }, describeDayLimit);
    if (!id) await mark(item.id, item.basis, { state: "failed", reason: dayLimitReason });
  }

  /** After an upload: drops the jobs of changed or withdrawn descriptions and starts the new ones. */
  const settle = (work: DescribeWork[]) => inTurn(async () => { for (const item of work) await start(item); });

  /**
   * A description still working with no job that may answer (the app stopped between storing it and
   * queuing its job) gets its job. Run by the sweep. Returns how many were started.
   */
  const reconcile = () => inTurn(async () => {
    let started = 0;
    for (const record of Object.values(store.safeRead().descriptions ?? {})) {
      if (record.deleted === true || record.state !== "working" || jobs.aliveRef("workout", record.id)) continue;
      await start({ id: record.id, action: "start", basis: describeBasis(record), input: describeInput(record) });
      started += 1;
    }
    return started;
  });

  const handler: JobHandler = {
    // The pictures are read from their files only here, for the lease: never into jobs.json.
    input(job) {
      const base = { kind: "workout", text: job.data.text, name: job.data.name, activity: job.data.activity, startedAt: job.data.startedAt, endedAt: job.data.endedAt, minutes: job.data.minutes };
      const count = typeof job.data.pictures === "number" ? job.data.pictures : 0;
      if (!count) return base;
      const kept = pictures?.read(job.ref, count) ?? null;
      if (!kept) throw new PlainError(picturesGoneReason);
      return { ...base, pictures: kept };
    },
    check: (job, output) => (typeof job.data.pictures === "number" && job.data.pictures > 0
      ? checkPicturesAnswer(output, String(job.data.text ?? ""))
      : checkWorkoutAnswer(output, String(job.data.text ?? ""))),
    async apply(job, value) {
      const stored = await mark(job.ref, String(job.data.basis), { state: "ready", result: value });
      if (!stored) throw new Error("The description was withdrawn or changed meanwhile.");
    },
    async failed(job, reason) { await mark(job.ref, String(job.data.basis), { state: "failed", reason }); },
    // Waiting for the allowance shows as failed with the plain reason; the job retries by itself and the
    // description becomes ready when it answers.
    async paused(job) { await mark(job.ref, String(job.data.basis), { state: "failed", reason: waitingForAllowance }); },
    words: { checks: failedChecksReason, slow: "It took too long, three times. Send it again.", other: "It could not be worked out. Send it again." },
  };

  return { settle, reconcile, handler };
}
export type Describe = ReturnType<typeof createDescribe>;
