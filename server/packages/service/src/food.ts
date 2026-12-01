// NavFit's food log in the service: the store, the estimate engine and the phone's route. The rules are in
// core. The store writes through the one atomic helper; each estimate is a job in the queue (the "chats"
// given to createFood start and cancel jobs), and the worker has its own prompt, prompts/food.md.
import { randomUUID } from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import type { AppleHealthSnapshot } from "@navaigate/navfit-core/health-data";
import {
  applyResult, emptyLog, expire, foodBodyLimit, foodDay, foodNow, foodPhotoLimit, foodRequest, foodResult, goalsOf, isoDay,
  localClock, mealAt, mergeSettings, nextGoalHistory, offsetOf, prune, totalsOf, type FoodEntry, type FoodItem, type FoodLog, type FoodSettings, type Meal,
} from "@navaigate/navfit-core/food";
import { writeFileAtomic, writeFileAtomicIfChanged } from "./atomic";
import { hasPhoneToken, type Also } from "./token";

export function newEntry(input: { text: string; meal?: Meal; at?: Date; offsetMinutes?: number; photo?: string | null; source: "phone" | "chat" }, now = new Date()): FoodEntry {
  const at = input.at ?? now;
  const clock = localClock(at, input.offsetMinutes);
  return {
    id: "food_" + randomUUID().replace(/-/g, "").slice(0, 16), day: clock.day, time: at.toISOString(),
    meal: input.meal ?? mealAt(at, input.offsetMinutes), text: input.text, photo: input.photo ?? null, state: "working", items: [],
    totals: { kcal: 0, protein: 0, carbs: 0, fat: 0 }, confidence: null, note: null, reason: null, source: input.source,
    createdAt: now.toISOString(), threadId: null,
  };
}


/** A JPEG starts with FF D8 FF. Returns the bytes, or a reason it was refused. */
export function readPhoto(base64: string): Buffer | string {
  const clean = base64.replace(/^data:image\/jpeg;base64,/, "");
  if (!/^[A-Za-z0-9+/=\s]+$/.test(clean)) return "The photo is not valid base64.";
  const bytes = Buffer.from(clean, "base64");
  if (bytes.length > foodPhotoLimit) return "The photo is larger than 2 MB.";
  if (bytes.length < 4 || bytes[0] !== 0xff || bytes[1] !== 0xd8 || bytes[2] !== 0xff) return "The photo must be a JPEG.";
  return bytes;
}

// MARK: - The store on disk

export function createFoodStore(directory: string, options: { now?: () => Date } = {}) {
  const file = path.join(directory, "food-log.json");
  const photos = path.join(directory, "food-photos");
  const now = options.now ?? (() => new Date());

  function read(): FoodLog {
    try {
      const got = JSON.parse(fs.readFileSync(file, "utf8")) as Partial<FoodLog>;
      const history = Array.isArray(got.goalHistory) ? got.goalHistory.filter((row) => row && typeof row.from === "string") : [];
      return {
        entries: Array.isArray(got.entries) ? got.entries : [], settings: { ...emptyLog().settings, ...(got.settings ?? {}) },
        ...(history.length ? { goalHistory: history } : {}),
      };
    } catch {
      return emptyLog();
    }
  }

  /** Written whole through the one atomic helper, readable by the owner only. The newest 400 days are kept. */
  function write(log: FoodLog) {
    const next = { ...log, entries: prune(log.entries, localClock(now()).day) };
    writeFileAtomicIfChanged(file, JSON.stringify(next));
  }

  function savePhoto(id: string, bytes: Buffer): { name: string; full: string } {
    fs.mkdirSync(photos, { recursive: true, mode: 0o700 });
    fs.chmodSync(photos, 0o700);
    const name = `${id}.jpg`;
    const full = path.join(photos, name);
    writeFileAtomic(full, bytes);
    return { name, full };
  }

  function removePhoto(name: string | null) {
    if (!name || name.includes("/") || name.includes("..")) return;
    try { fs.rmSync(path.join(photos, name)); } catch { /* already gone */ }
  }

  /** Runs one change on the log under a simple in-process lock, so two writes never cross. */
  let queue = Promise.resolve();
  function change<T>(work: (log: FoodLog) => { log: FoodLog; value: T }): Promise<T> {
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

  return { file, photos, read, change, hold, savePhoto, removePhoto, photoPath: (name: string) => path.join(photos, name) };
}
export type FoodStore = ReturnType<typeof createFoodStore>;

/** Each estimate is a job in the queue. */
export type FoodJobs = {
  /** Queues the estimate and returns the job's id. */
  start(entry: FoodEntry, photoPath: string | null): Promise<string>;
  /** Cancels a job (the meal was deleted). */
  remove(jobId: string): Promise<void>;
  /** Why a meal still working after five minutes is failed, when its job says more than the plain timeout. */
  waitingReason?(jobId: string): string | null;
};

export function createFood(store: FoodStore, chats: FoodJobs, apple: () => AppleHealthSnapshot, clock = { now: () => Date.now() }) {

  async function add(input: { text: string; meal?: Meal; at?: Date; offsetMinutes?: number; photo?: Buffer; source: "phone" | "chat" }): Promise<FoodEntry> {
    let entry = newEntry({ text: input.text, meal: input.meal, at: input.at, offsetMinutes: input.offsetMinutes, source: input.source }, new Date(clock.now()));
    let photoPath: string | null = null;
    if (input.photo) {
      const saved = store.savePhoto(entry.id, input.photo);
      entry = { ...entry, photo: saved.name };
      photoPath = saved.full;
    }
    await store.change((log) => ({ log: { ...log, entries: [...log.entries, entry] }, value: null }));
    try {
      const threadId = await chats.start(entry, photoPath);
      entry = { ...entry, threadId };
      await store.change((log) => ({ log: { ...log, entries: log.entries.map((e) => (e.id === entry.id ? { ...e, threadId } : e)) }, value: null }));
    } catch (cause) {
      const reason = `The estimate could not start: ${cause instanceof Error ? cause.message : String(cause)}`.slice(0, 300);
      entry = { ...entry, state: "failed", reason };
      await store.change((log) => ({ log: { ...log, entries: log.entries.map((e) => (e.id === entry.id ? { ...e, state: "failed" as const, reason } : e)) }, value: null }));
    }
    return entry;
  }

  /** The estimating chat's answer. */
  async function result(id: string, json: unknown, fromThread?: string): Promise<FoodEntry> {
    const parsed = foodResult.safeParse(json);
    if (!parsed.success) throw new Error("The result does not match the shape: " + parsed.error.issues.slice(0, 3).map((i) => `${i.path.join(".") || "root"} ${i.message}`).join("; "));
    const saved = await store.change((log) => {
      const entry = log.entries.find((e) => e.id === id);
      if (!entry) throw new Error(`No food entry ${id}.`);
      if (fromThread && entry.threadId && entry.threadId !== fromThread) throw new Error("Only the chat working out this meal can answer for it.");
      const next = applyResult(entry, parsed.data);
      return { log: { ...log, entries: log.entries.map((e) => (e.id === id ? next : e)) }, value: next };
    });
    return saved;
  }

  async function edit(id: string, change: { items?: FoodItem[]; meal?: Meal }) {
    return store.change((log) => {
      const entry = log.entries.find((e) => e.id === id);
      if (!entry) throw new Error(`No food entry ${id}.`);
      const next: FoodEntry = {
        ...entry,
        ...(change.meal ? { meal: change.meal } : {}),
        ...(change.items ? { items: change.items, totals: totalsOf(change.items), state: "ready" as const, reason: null } : {}),
      };
      return { log: { ...log, entries: log.entries.map((e) => (e.id === id ? next : e)) }, value: next };
    });
  }

  async function remove(id: string) {
    const gone = await store.change((log) => {
      const entry = log.entries.find((e) => e.id === id);
      if (!entry) throw new Error(`No food entry ${id}.`);
      return { log: { ...log, entries: log.entries.filter((e) => e.id !== id) }, value: entry };
    });
    store.removePhoto(gone.photo);
    if (gone.threadId) void chats.remove(gone.threadId).catch(() => {});
    return gone;
  }

  /** Saves a change to the goals and the offset, and dates a goal change from today on, in one write. */
  async function settings(change: Partial<FoodSettings>) {
    return store.change((log) => {
      const next = mergeSettings(log.settings, change);
      const goalHistory = nextGoalHistory(log, goalsOf(next), today());
      const { goalHistory: _old, ...rest } = log;
      return { log: { ...rest, settings: next, ...(goalHistory ? { goalHistory } : {}) }, value: next };
    });
  }

  /**
   * Marks slow estimates as failed. Run every half minute. The jobs are not
   * cancelled: a late answer still counts and turns the meal ready. A meal whose job is waiting for the
   * AI allowance says so.
   */
  async function sweep() {
    const stale = await store.change((log) => {
      const jobOf = new Map(log.entries.filter((e) => e.state === "working" && e.threadId).map((e) => [e.id, e.threadId!]));
      const { log: next, stale } = expire(log, clock.now());
      const entries = next.entries.map((entry) => {
        const job = jobOf.get(entry.id);
        if (!job || entry.state !== "failed" || !stale.includes(job)) return entry;
        const reason = chats.waitingReason?.(job) ?? null;
        return reason ? { ...entry, reason } : entry;
      });
      return { log: { ...next, entries }, value: stale };
    });
    return stale.length;
  }

  const today = () => localClock(new Date(clock.now())).day;
  const day = (on = today()) => foodDay(store.read(), apple(), on, today());
  const now = () => foodNow(store.read(), apple(), today());

  return { add, result, edit, remove, settings, sweep, day, now, today };
}
export type Food = ReturnType<typeof createFood>;

// MARK: - The phone's route

const reply = (status: number, body: unknown, headers: Record<string, string> = {}) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json", "cache-control": "no-store", ...headers } });
const refuse = (status: number, error: string, headers?: Record<string, string>) => reply(status, { ok: false, error }, headers);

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

const strip = (entry: FoodEntry) => {
  const { threadId: _thread, ...rest } = entry;
  return rest;
};

export function createFoodRoute(food: Food, tokenFile?: string, also?: Also) {
  async function handle(request: Request): Promise<Response> {
    if (!hasPhoneToken(request, tokenFile, also)) return refuse(401, "Missing or wrong token.", { "www-authenticate": "Bearer" });
    if (request.method === "GET") {
      const asked = new URL(request.url).searchParams.get("day");
      if (asked && !isoDay.safeParse(asked).success) return refuse(400, "day must look like 2026-11-29.");
      return reply(200, food.day(asked || undefined));
    }
    if (request.method !== "POST") return refuse(405, "Use GET or POST.");
    if (!/^application\/json\b/i.test(request.headers.get("content-type") ?? "")) return refuse(415, "Send JSON.");
    const declared = Number(request.headers.get("content-length"));
    if (Number.isFinite(declared) && declared > foodBodyLimit) return refuse(413, "The request is larger than 3 MB.");
    const text = await readBounded(request, foodBodyLimit);
    if (text === null) return refuse(413, "The request is larger than 3 MB.");
    let json: unknown;
    try { json = JSON.parse(text); } catch { return refuse(400, "The request is not valid JSON."); }
    const parsed = foodRequest.safeParse(json);
    if (!parsed.success) return refuse(400, "The request does not match: " + (parsed.error.issues[0]?.path.join(".") || "op") + " " + (parsed.error.issues[0]?.message ?? ""));
    const body = parsed.data;
    try {
      switch (body.op) {
        case "add": {
          let photo: Buffer | undefined;
          if (body.photo) {
            const read = readPhoto(body.photo);
            if (typeof read === "string") return refuse(400, read);
            photo = read;
          }
          if (!body.text && !photo) return refuse(400, "Say what you ate or send a photo.");
          const entry = await food.add({ text: body.text, meal: body.meal, at: body.at ? new Date(body.at) : undefined, offsetMinutes: body.at ? offsetOf(body.at) : undefined, photo, source: "phone" });
          return reply(200, { ok: true, entry: strip(entry) });
        }
        case "edit":
          return reply(200, { ok: true, entry: strip(await food.edit(body.id, { items: body.items, meal: body.meal })) });
        case "delete":
          await food.remove(body.id);
          return reply(200, { ok: true });
        case "settings":
        {
          const { op: _op, ...change } = body;
          return reply(200, { ok: true, settings: await food.settings(change) });
        }
      }
    } catch (cause) {
      const message = cause instanceof Error ? cause.message : String(cause);
      return refuse(/^No food entry/.test(message) ? 404 : 500, message.slice(0, 200));
    }
  }
  return { handle };
}
