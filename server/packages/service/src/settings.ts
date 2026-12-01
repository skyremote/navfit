// Settings come from environment variables and from files under two folders: the data root (the stores,
// written by the app only) and the secrets root (tokens, read only). The same program runs on a Mac for
// tests and in a container; only these values change.
import { createHash, timingSafeEqual } from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

export type Settings = {
  /** The stores. */
  dataRoot: string;
  /** Tokens and keys. Read only. */
  secretsRoot: string;
  /** The nightly copies. */
  backupsRoot: string;
  /** Where the worker's prompts are (food.md, summary.md). */
  promptsRoot: string;
  host: string;
  /** The public listener (behind your https proxy or tunnel): the phone routes, /reader/card, /healthz and /oura/callback. */
  publicPort: number;
  /** The LAN listener: /reader/card, /healthz, /internal/jobs/*, /admin/export and (see lanPhone) the phone routes. */
  lanPort: number;
  /**
   * The LAN listener also serves the five phone routes, behind the same phone token, for clients on the
   * home network. On unless NAVFIT_LAN_PHONE=off.
   */
  lanPhone: boolean;
  /**
   * The public listener sits behind Cloudflare (a Cloudflare Tunnel or proxy), so failed sign-ins are
   * counted by Cloudflare's CF-Connecting-IP header. Off unless NAVFIT_BEHIND_CLOUDFLARE=on: without
   * Cloudflare in front, anyone could send that header, so only the socket address is used.
   */
  behindCloudflare: boolean;
  /** Oura stays off unless this is set ("on"). */
  oura: boolean;
  /**
   * Oura's app keys, redirect and tokens (oura.env, oura.redirect, oura.tokens.json). Under the data root
   * by default, because a refresh rewrites the tokens and the secrets folder is mounted read only.
   */
  ouraDir: string;
  /** This instance's stable name for the Oura lock (NAVFIT_INSTANCE, default the host name). */
  instance: string;
  /** The timers: the food sweep, the summary check and the nightly backup. Off in most tests. */
  timers: boolean;
  /** When the nightly backup runs, in its own zone. */
  backupAt: string;
  backupZone: string;
  backupsKept: number;
  logDays: number;
};

export function loadSettings(env: NodeJS.ProcessEnv = process.env): Settings {
  const dataRoot = path.resolve(env.NAVFIT_DATA ?? "./data");
  const secretsRoot = path.resolve(env.NAVFIT_SECRETS ?? "./secrets");
  const port = (value: string | undefined, fallback: number) => {
    const n = Number(value ?? fallback);
    if (!Number.isInteger(n) || n < 0 || n > 65_535) throw new Error(`Not a port: ${value}`);
    return n;
  };
  return {
    dataRoot,
    secretsRoot,
    backupsRoot: path.resolve(env.NAVFIT_BACKUPS ?? path.join(dataRoot, "..", "backups")),
    promptsRoot: path.resolve(env.NAVFIT_PROMPTS ?? path.join(import.meta.dirname ?? ".", "..", "prompts")),
    host: env.NAVFIT_HOST ?? "0.0.0.0",
    publicPort: port(env.NAVFIT_PUBLIC_PORT, 8080),
    lanPort: port(env.NAVFIT_LAN_PORT, 8091),
    lanPhone: env.NAVFIT_LAN_PHONE !== "off",
    behindCloudflare: env.NAVFIT_BEHIND_CLOUDFLARE === "on",
    oura: env.NAVFIT_OURA === "on",
    ouraDir: path.resolve(env.NAVFIT_OURA_DIR ?? path.join(dataRoot, "oura")),
    instance: env.NAVFIT_INSTANCE || os.hostname(),
    timers: env.NAVFIT_TIMERS !== "off",
    backupAt: env.NAVFIT_BACKUP_AT ?? "03:30",
    backupZone: env.NAVFIT_BACKUP_ZONE || Intl.DateTimeFormat().resolvedOptions().timeZone || "UTC",
    backupsKept: Number(env.NAVFIT_BACKUPS_KEPT ?? 30),
    logDays: Number(env.NAVFIT_LOG_DAYS ?? 30),
  };
}

/** The secret files, by name. */
export const secretFiles = (settings: Settings) => ({
  /** The phone token (plain text: the phone sends it as it is). */
  phone: path.join(settings.secretsRoot, "phone.token"),
  /** The worker's token (plain text: the worker needs to send it). */
  worker: path.join(settings.secretsRoot, "worker.token"),
  /** The dashboards' read tokens: { "laptop": { "sha256": "..." } }. Only hashes. */
  readers: path.join(settings.secretsRoot, "reader-tokens.json"),
  /** The admin tokens for /admin/export, in the same form. */
  admins: path.join(settings.secretsRoot, "admin-tokens.json"),
  /** Named clients (a dashboard, an agent): { "laptop": { "sha256": "...", "scopes": ["health", "reader"] } }. Only hashes. */
  clients: path.join(settings.secretsRoot, "clients.json"),
});

const sha256 = (text: string) => createHash("sha256").update(text).digest();
export const bearerOf = (request: Request) => /^Bearer\s+(\S+)\s*$/i.exec(request.headers.get("authorization") ?? "")?.[1] ?? null;

/** The name of the client whose token hash is in `file` ({ name: { sha256 } }), or null. Constant-time per entry. */
export function namedToken(request: Request, file: string): string | null {
  const given = bearerOf(request);
  if (!given) return null;
  let table: Record<string, { sha256?: unknown; revoked?: unknown }>;
  try { table = JSON.parse(fs.readFileSync(file, "utf8")); } catch { return null; }
  const digest = sha256(given);
  let found: string | null = null;
  for (const [name, entry] of Object.entries(table ?? {})) {
    if (typeof entry?.sha256 !== "string" || !/^[0-9a-f]{64}$/.test(entry.sha256) || entry.revoked) continue;
    if (timingSafeEqual(digest, Buffer.from(entry.sha256, "hex"))) found = name;
  }
  return found;
}

/** True when the request carries the plain token kept in `file` (at least 32 characters). Hashed, constant-time. */
export function plainToken(request: Request, file: string): boolean {
  const given = bearerOf(request);
  let expected: string;
  try { expected = fs.readFileSync(file, "utf8").trim(); } catch { return false; }
  if (!given || expected.length < 32) return false;
  return timingSafeEqual(sha256(given), sha256(expected));
}

// MARK: - Named clients

/** What a named client may do: "health" opens the five /health/* routes, "reader" opens /reader/card. */
export const clientScopes = ["health", "reader"] as const;
export type ClientScope = (typeof clientScopes)[number];
export type Client = { name: string; scopes: ClientScope[] };

/**
 * The named clients in secrets/clients.json, re-read whenever the file changes (its inode, size or time:
 * a safe editor replaces it by rename). Only hashes are kept; an entry with `revoked` set, a bad hash or
 * no known scope is left out. A file that cannot be read gives no clients (every client token refused).
 */
export function createClients(file: string) {
  let seen = "";
  let table: Array<{ name: string; digest: Buffer; scopes: ClientScope[] }> = [];
  function load() {
    let stamp: string;
    try { const s = fs.statSync(file); stamp = `${s.ino}:${s.size}:${s.mtimeMs}`; } catch { seen = ""; table = []; return; }
    if (stamp === seen) return;
    seen = stamp;
    table = [];
    let parsed: Record<string, { sha256?: unknown; scopes?: unknown; revoked?: unknown }>;
    try { parsed = JSON.parse(fs.readFileSync(file, "utf8")); } catch { return; }
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) return;
    for (const [name, entry] of Object.entries(parsed)) {
      if (typeof entry?.sha256 !== "string" || !/^[0-9a-f]{64}$/.test(entry.sha256) || entry.revoked) continue;
      const scopes = (Array.isArray(entry.scopes) ? entry.scopes : []).filter((s): s is ClientScope => clientScopes.includes(s as ClientScope));
      if (scopes.length) table.push({ name, digest: Buffer.from(entry.sha256, "hex"), scopes });
    }
  }
  /** The client whose token the request carries, or null. Constant-time per entry. */
  function of(request: Request): Client | null {
    const given = bearerOf(request);
    if (!given) return null;
    load();
    const digest = sha256(given);
    let found: Client | null = null;
    for (const entry of table) if (timingSafeEqual(digest, entry.digest)) found = { name: entry.name, scopes: entry.scopes };
    return found;
  }
  /** The client's name when it holds `scope`, or null. */
  const withScope = (request: Request, scope: ClientScope) => { const client = of(request); return client?.scopes.includes(scope) ? client.name : null; };
  return { of, withScope };
}
export type Clients = ReturnType<typeof createClients>;
