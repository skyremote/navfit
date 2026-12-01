// The phone token check: the token file is read on every request, both sides are hashed with SHA-256 and
// compared in constant time. There is no default file; with no file every request is refused.
import { createHash, randomBytes, timingSafeEqual } from "node:crypto";
import fs from "node:fs";
import path from "node:path";

/** Makes the token file (32 random bytes as hex, owner-only) if it is missing. Never returns or logs the token. */
export function ensureHealthIngestToken(file: string) {
  fs.mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 });
  try {
    fs.writeFileSync(file, randomBytes(32).toString("hex") + "\n", { flag: "wx", mode: 0o600 });
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== "EEXIST") throw error;
  }
}

export function readToken(file: string) {
  try {
    const token = fs.readFileSync(file, "utf8").trim();
    return token.length >= 32 ? token : null;
  } catch { return null; }
}

// Hash both sides first: timingSafeEqual needs equal lengths, and hashing hides the length too.
export function sameToken(given: string, expected: string) {
  const digest = (text: string) => createHash("sha256").update(text).digest();
  return timingSafeEqual(digest(given), digest(expected));
}

/** True when the request carries this server's phone token. For the other routes the phone uses. */
export function hasPhoneToken(request: Request, tokenFile?: string, also?: Also) {
  const expected = tokenFile ? readToken(tokenFile) : null;
  const given = /^Bearer\s+(\S+)\s*$/i.exec(request.headers.get("authorization") ?? "")?.[1];
  return (!!expected && !!given && sameToken(given, expected)) || (!!expected && !!also?.(request));
}

/**
 * A second way into the phone routes: a named client holding the "health" scope. Only asked when the phone token is set up, so the routes still answer as before without one.
 */
export type Also = (request: Request) => boolean;

