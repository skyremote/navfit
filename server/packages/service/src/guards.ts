// The request log, the rate limits and the Oura lock.
import { createHash } from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

// MARK: - The request log

/** One JSON line per request: never a body, a header or a token. */
export type LogLine = { time: string; method: string; path: string; status: number; ms: number; client: string; bytesIn: number; bytesOut: number; listener: string; cfRay: string | null };

export function createRequestLog(dataRoot: string, keepDays: number) {
  const dir = path.join(dataRoot, "logs");
  return {
    dir,
    write(line: LogLine) {
      try {
        fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
        fs.appendFileSync(path.join(dir, `requests-${line.time.slice(0, 10)}.jsonl`), JSON.stringify(line) + "\n", { mode: 0o600 });
      } catch { /* a full disk never stops an answer */ }
    },
    /** Drops the files older than `keepDays`. */
    prune(now = Date.now()) {
      const first = new Date(now - keepDays * 86_400_000).toISOString().slice(0, 10);
      let names: string[] = [];
      try { names = fs.readdirSync(dir); } catch { return; }
      for (const name of names) {
        const day = /^requests-(\d{4}-\d{2}-\d{2})\.jsonl$/.exec(name)?.[1];
        if (day && day < first) fs.rmSync(path.join(dir, name), { force: true });
      }
    },
  };
}

// MARK: - Rate limits

/** A sliding one-minute window per key. */
export function createLimiter(perMinute: number, clock = { now: () => Date.now() }) {
  const hits = new Map<string, number[]>();
  const recent = (key: string) => {
    const now = clock.now();
    const list = (hits.get(key) ?? []).filter((t) => now - t < 60_000);
    hits.set(key, list);
    return list;
  };
  return {
    /** Counts one hit; false when the key is already at its limit. */
    take(key: string) {
      const list = recent(key);
      if (list.length >= perMinute) return false;
      list.push(clock.now());
      return true;
    },
    /** True when the key is at its limit, without counting. */
    full: (key: string) => recent(key).length >= perMinute,
    /** Counts one hit without a check (for failed sign-ins, counted after the answer). */
    add(key: string) { recent(key).push(clock.now()); },
    /** Forget old keys. */
    prune() { for (const key of [...hits.keys()]) if (!recent(key).length) hits.delete(key); },
  };
}

/** A short, one-way name for a token, for the limiter's keys. Never logged. */
export const tokenKey = (bearer: string) => createHash("sha256").update(bearer).digest("hex").slice(0, 16);

// MARK: - The Oura lock

/**
 * Only one process may refresh Oura's tokens (a refresh token may work once only). The lock is a file
 * in the data folder holding the owner's host and process id. A lock left by a process that has gone,
 * on this same host, is taken over; one held by another host is never taken.
 */
export function takeOuraLock(dataRoot: string, host = os.hostname()) {
  const file = path.join(dataRoot, "oura.lock");
  // `host` is the instance's stable name (NAVFIT_INSTANCE, or the compose `hostname:`), not a container's
  // id: a container gets a new id on every recreate, and a lock left by an unclean stop must not then
  // look as if another machine held it.
  const me = { host, pid: process.pid, at: new Date().toISOString() };
  fs.mkdirSync(dataRoot, { recursive: true, mode: 0o700 });
  for (let tries = 0; tries < 2; tries++) {
    try {
      fs.writeFileSync(file, JSON.stringify(me), { flag: "wx", mode: 0o600 });
      return { file, release: () => { try { if (JSON.parse(fs.readFileSync(file, "utf8")).pid === me.pid) fs.rmSync(file); } catch { /* gone */ } } };
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code !== "EEXIST") throw error;
      let held: { host?: string; pid?: number } = {};
      try { held = JSON.parse(fs.readFileSync(file, "utf8")); } catch { /* unreadable: treat as stale */ }
      // Signal 0 only asks whether the process exists; EPERM means it exists but belongs to someone else.
      const alive = (() => { try { process.kill(held.pid ?? -1, 0); return true; } catch (e) { return (e as NodeJS.ErrnoException).code === "EPERM"; } })();
      if (held.host && held.host !== me.host) throw new Error(`Oura is refreshed by ${held.host}; this process will not refresh it.`);
      if (alive && held.pid !== me.pid) throw new Error(`Oura is refreshed by process ${held.pid}; this process will not refresh it.`);
      fs.rmSync(file, { force: true });
    }
  }
  throw new Error("The Oura lock could not be taken.");
}
