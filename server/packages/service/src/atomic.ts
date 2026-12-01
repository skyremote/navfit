// The one way every store writes a file: a temporary file beside it, the bytes flushed to disk, then a
// rename over the old file, readable by the owner only (0600). A crash at any point leaves either the
// whole old file or the whole new one, never half of each. The folder is made owner-only (0700).
import { randomBytes } from "node:crypto";
import fs from "node:fs";
import path from "node:path";

export function writeFileAtomic(file: string, data: string | Uint8Array, options: { mode?: number } = {}) {
  const mode = options.mode ?? 0o600;
  const directory = path.dirname(file);
  fs.mkdirSync(directory, { recursive: true, mode: 0o700 });
  const temp = `${file}.${process.pid}.${randomBytes(4).toString("hex")}.tmp`;
  try {
    const handle = fs.openSync(temp, "wx", mode);
    try {
      fs.writeFileSync(handle, data);
      fs.fsyncSync(handle);
    } finally {
      fs.closeSync(handle);
    }
    fs.chmodSync(temp, mode);
    fs.renameSync(temp, file);
  } catch (error) {
    fs.rmSync(temp, { force: true });
    throw error;
  }
  // Flush the folder too, so the rename itself survives a power cut. Not every file system allows it.
  try {
    const dir = fs.openSync(directory, "r");
    try { fs.fsyncSync(dir); } finally { fs.closeSync(dir); }
  } catch { /* the rename is still done */ }
}

/**
 * The same write, skipped when the file already holds exactly these bytes. The stores call it on every
 * change, so a check or a sweep that changed nothing leaves the file (and its time) as it was.
 */
export function writeFileAtomicIfChanged(file: string, data: string | Uint8Array) {
  try {
    const now = fs.readFileSync(file);
    if (now.equals(typeof data === "string" ? Buffer.from(data, "utf8") : Buffer.from(data))) return false;
  } catch { /* no file yet: write it */ }
  writeFileAtomic(file, data);
  return true;
}
