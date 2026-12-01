// A service on a throwaway data root with made-up tokens, for the tests.
import { createHash } from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { createService, type OuraSource } from "../src/service";
import { loadSettings } from "../src/settings";

export const tokens = {
  phone: "phone-made-up-token-0123456789abcdef0123456789abcdef",
  worker: "worker-made-up-token-0123456789abcdef0123456789abcd",
  reader: "reader-made-up-token-0123456789abcdef0123456789abcd",
  admin: "admin-made-up-token-0123456789abcdef0123456789abcdef",
};
const hash = (text: string) => createHash("sha256").update(text).digest("hex");

export function writeSecrets(secrets: string) {
  fs.mkdirSync(secrets, { recursive: true, mode: 0o700 });
  fs.writeFileSync(path.join(secrets, "phone.token"), tokens.phone + "\n", { mode: 0o600 });
  fs.writeFileSync(path.join(secrets, "worker.token"), tokens.worker + "\n", { mode: 0o600 });
  fs.writeFileSync(path.join(secrets, "reader-tokens.json"), JSON.stringify({ "reader-test": { sha256: hash(tokens.reader) } }), { mode: 0o600 });
  fs.writeFileSync(path.join(secrets, "admin-tokens.json"), JSON.stringify({ "admin-test": { sha256: hash(tokens.admin) } }), { mode: 0o600 });
}

export function makeService(options: { oura?: OuraSource; root?: string; env?: Record<string, string> } = {}) {
  const root = options.root ?? fs.mkdtempSync(path.join(os.tmpdir(), "navfit-test-"));
  const data = path.join(root, "data");
  const secrets = path.join(root, "secrets");
  writeSecrets(secrets);
  const settings = loadSettings({ NAVFIT_DATA: data, NAVFIT_SECRETS: secrets, NAVFIT_BACKUPS: path.join(root, "backups"), NAVFIT_TIMERS: "off", ...options.env });
  const service = createService(settings, { log: () => {}, ...(options.oura ? { oura: options.oura } : {}) });
  const auth = (token: string, extra: Record<string, string> = {}) => ({ authorization: `Bearer ${token}`, ...extra });
  return {
    root, data, secrets, settings, service, auth,
    pub: (url: string, init: RequestInit = {}) => service.publicApp.request("http://public.test" + url, init),
    lan: (url: string, init: RequestInit = {}) => service.lanApp.request("http://lan.test" + url, init),
    /** For the worker: its fetch goes to the LAN listener. */
    lanFetch: (url: string, init: RequestInit) => service.lanApp.request(url, init) as Promise<Response>,
    phone: (url: string, init: RequestInit = {}) => service.publicApp.request("http://public.test" + url, { ...init, headers: { ...auth(tokens.phone), ...(init.headers as Record<string, string> | undefined) } }),
    cleanup: () => fs.rmSync(root, { recursive: true, force: true }),
  };
}

/** A tiny real JPEG header, enough for the JPEG check. */
export const jpeg = Buffer.from([0xff, 0xd8, 0xff, 0xe0, 0x00, 0x10, 0x4a, 0x46, 0x49, 0x46, 0x00, 0x01, 0xff, 0xd9]);

export const goodFood = { items: [{ name: "porridge", grams: 250, kcal: 180, protein: 6, carbs: 30, fat: 3.5 }, { name: "banana", grams: 120, kcal: 107, protein: 1.3, carbs: 27, fat: 0.4 }], confidence: "medium", note: "Assumed porridge made with water." };
