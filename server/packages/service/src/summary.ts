// NavFit's day summary in the service: the store and the engine. The rules are in core. The store writes
// through the one atomic helper; each summary is a job in the queue.
import fs from "node:fs";
import path from "node:path";
import {
  emptySummaryLog, factNumbers, checkSummary, outdated, requiredNumbers, shown, summaryBasis, summaryDue, summaryKeepDays, summaryLimit, summaryTimeoutMs,
  type Pending, type SummaryFacts, type SummaryKind, type SummaryLog, type SummaryVersion,
} from "@navaigate/navfit-core/summary";
import { writeFileAtomicIfChanged } from "./atomic";

// MARK: - The store

export function createSummaryStore(directory: string) {
  const file = path.join(directory, "navfit-summaries.json");

  function read(): SummaryLog {
    try {
      const got = JSON.parse(fs.readFileSync(file, "utf8")) as Partial<SummaryLog>;
      return { days: got.days && typeof got.days === "object" ? got.days : {}, starts: got.starts && typeof got.starts === "object" ? got.starts : {}, pending: got.pending ?? null };
    } catch {
      return emptySummaryLog();
    }
  }

  /** Written whole through the one atomic helper, readable by the owner only. Only the last 400 days are kept. */
  function write(log: SummaryLog) {
    const keep = (record: Record<string, unknown>) => Object.fromEntries(Object.entries(record).sort(([a], [b]) => a.localeCompare(b)).slice(-summaryKeepDays));
    const next = { days: keep(log.days), starts: keep(log.starts), pending: log.pending };
    writeFileAtomicIfChanged(file, JSON.stringify(next));
  }

  /** Runs one change on the log under a simple in-process lock, so two writes never cross. */
  let queue = Promise.resolve();
  function change<T>(work: (log: SummaryLog) => { log: SummaryLog; value: T }): Promise<T> {
    const run = queue.then(() => {
      const { log, value } = work(read());
      write(log);
      return value;
    });
    queue = run.then(() => undefined, () => undefined);
    return run;
  }

  /** Holds the lock while `work` runs, without changing anything (for the nightly backup). */
  function hold<T>(work: () => T | Promise<T>): Promise<T> {
    const run = queue.then(work);
    queue = run.then(() => undefined, () => undefined);
    return run;
  }

  return { file, read, change, hold };
}
export type SummaryStore = ReturnType<typeof createSummaryStore>;

/** Each summary is a job in the queue. */
export type SummaryJobs = {
  /** Queues the summary and returns the job's id. */
  start(id: string, kind: SummaryKind, facts: SummaryFacts): Promise<string>;
  /** Cancels a job. */
  remove(jobId: string): Promise<void>;
};

export function createSummary(store: SummaryStore, chats: SummaryJobs, clock = { now: () => Date.now() }) {

  /**
   * Starts a summary when one is due (or when `force` asks, still within the day's limit). The pending
   * record and the start count are saved before the chat starts, so two checks never start two chats.
   *
   * A shown version written from numbers last night no longer has is
   * withdrawn here, at once and whether or not a new one can start. Words that contradict the rings beside
   * them are worse than no words. Each version keeps the numbers it was written from (`basis`).
   */
  async function check(facts: SummaryFacts, force = false): Promise<{ started: SummaryKind | null; reason?: string }> {
    const now = clock.now();
    const claimed = await store.change((log) => {
      // A chat that never answered is given up: it still counts towards the day's three.
      let stale: string | null = null;
      if (log.pending && now - log.pending.startedAt >= summaryTimeoutMs) {
        stale = log.pending.threadId;
        log = { ...log, pending: null };
      }
      // The kind is read before the withdrawal, so the new summary is of the kind it replaces.
      let kind = summaryDue(log, facts, now);
      const gone = new Set(outdated(log, facts));
      if (gone.size) {
        const at = new Date(now).toISOString();
        log = { ...log, days: { ...log.days, [facts.day]: (log.days[facts.day] ?? []).map((v) => (gone.has(v) ? { ...v, withdrawn: at } : v)) } };
      }
      if (!kind && force && facts.recovery && !log.pending && (log.starts[facts.day] ?? 0) < summaryLimit) kind = shown(log.days[facts.day]).length ? "workout" : "morning";
      if (!kind) return { log, value: { stale, pending: null as Pending | null } };
      const pending: Pending = {
        id: `${facts.day.replace(/-/g, "")}-${now.toString(36)}`, day: facts.day, kind, threadId: null, startedAt: now,
        workouts: facts.workouts.count, numbers: factNumbers(facts), basis: summaryBasis(facts), required: requiredNumbers(facts),
      };
      return { log: { ...log, pending, starts: { ...log.starts, [facts.day]: (log.starts[facts.day] ?? 0) + 1 } }, value: { stale, pending } };
    });
    if (claimed.stale) void chats.remove(claimed.stale).catch(() => {});
    const pending = claimed.pending;
    if (!pending) {
      const log = store.read();
      const reason = !facts.recovery ? "No score for last night yet."
        : facts.nightArrived === false && !shown(log.days[facts.day]).length ? "Last night's data has not fully arrived yet."
        : (log.starts[facts.day] ?? 0) >= summaryLimit ? "Three summaries already today."
        : log.pending ? "A summary is already being written." : "Nothing new since the last summary.";
      return { started: null, reason };
    }
    try {
      const threadId = await chats.start(pending.id, pending.kind, facts);
      await store.change((log) => ({ log: log.pending?.id === pending.id ? { ...log, pending: { ...log.pending, threadId } } : log, value: null }));
      return { started: pending.kind };
    } catch (cause) {
      await store.change((log) => ({ log: log.pending?.id === pending.id ? { ...log, pending: null } : log, value: null }));
      return { started: null, reason: `The chat could not start: ${cause instanceof Error ? cause.message : String(cause)}`.slice(0, 300) };
    }
  }

  /** The chat's answer. Only the chat that was started for this summary may answer. */
  async function result(id: string, json: unknown, fromThread?: string): Promise<SummaryVersion> {
    const pending = store.read().pending;
    if (!pending || pending.id !== id) throw new Error(`No summary ${id} is being written.`);
    if (fromThread && pending.threadId && pending.threadId !== fromThread) throw new Error("Only the chat writing this summary can answer for it.");
    const checked = checkSummary(json, pending.numbers, pending.required ?? []);
    if ("problem" in checked) throw new Error(checked.problem);
    const saved = await store.change((log) => {
      if (log.pending?.id !== id) throw new Error(`No summary ${id} is being written.`);
      // The numbers the chat was given when it started, not the ones of the moment it answers.
      const version: SummaryVersion = {
        at: new Date(clock.now()).toISOString(), kind: pending.kind, title: checked.title, text: checked.text,
        ms: clock.now() - pending.startedAt, workouts: pending.workouts, ...(pending.basis ? { basis: pending.basis } : {}),
      };
      return { log: { ...log, pending: null, days: { ...log.days, [pending.day]: [...(log.days[pending.day] ?? []), version] } }, value: version };
    });
    return saved;
  }

  /** Every shown version of a day, oldest first (withdrawn ones stay on disk only). */
  const day = (on: string) => shown(store.read().days[on]);
  /** The days that have a summary, each with its shown versions, for the feeds. */
  const all = () => Object.fromEntries(Object.entries(store.read().days).map(([key, versions]) => [key, shown(versions)]).filter(([, versions]) => versions.length));

  /** Withdraws every shown version of a day (kept on disk, marked), then starts a new one within the day's three. */
  async function redo(facts: SummaryFacts) {
    const at = new Date(clock.now()).toISOString();
    const count = await store.change((log) => {
      const versions = log.days[facts.day] ?? [];
      const live = shown(versions).length;
      return { log: { ...log, days: { ...log.days, [facts.day]: versions.map((v) => (v.withdrawn ? v : { ...v, withdrawn: at })) } }, value: live };
    });
    return { withdrawn: count, ...(await check(facts, true)) };
  }

  return { check, result, day, all, redo };
}
export type Summary = ReturnType<typeof createSummary>;
