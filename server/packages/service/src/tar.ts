// A small tar (ustar) writer and reader for the export and the nightly backup, so the image needs no
// archive tool. Plain files only; the system's own `tar -x` restores what it writes.
import fs from "node:fs";
import path from "node:path";

export type TarEntry = { name: string; data: Buffer; mode?: number; mtime?: number };

function header(entry: TarEntry): Buffer {
  const block = Buffer.alloc(512, 0);
  let name = entry.name;
  let prefix = "";
  if (Buffer.byteLength(name) > 100) {
    const cut = name.lastIndexOf("/", 155);
    if (cut <= 0 || Buffer.byteLength(name.slice(cut + 1)) > 100) throw new Error(`Name too long for tar: ${name}`);
    prefix = name.slice(0, cut);
    name = name.slice(cut + 1);
  }
  const put = (text: string, at: number, size: number) => block.write(text, at, size, "utf8");
  const octal = (value: number, size: number) => value.toString(8).padStart(size - 1, "0") + "\0";
  put(name, 0, 100);
  put(octal(entry.mode ?? 0o600, 8), 100, 8);
  put(octal(0, 8), 108, 8);
  put(octal(0, 8), 116, 8);
  put(octal(entry.data.length, 12), 124, 12);
  put(octal(Math.floor((entry.mtime ?? Date.now()) / 1000), 12), 136, 12);
  put("        ", 148, 8);
  put("0", 156, 1);
  put("ustar\0", 257, 6);
  put("00", 263, 2);
  put(prefix, 345, 155);
  let sum = 0;
  for (const byte of block) sum += byte;
  put(sum.toString(8).padStart(6, "0") + "\0 ", 148, 8);
  return block;
}

export function writeTar(entries: TarEntry[]): Buffer {
  const parts: Buffer[] = [];
  for (const entry of entries) {
    parts.push(header(entry), entry.data);
    const pad = (512 - (entry.data.length % 512)) % 512;
    if (pad) parts.push(Buffer.alloc(pad, 0));
  }
  parts.push(Buffer.alloc(1024, 0));
  return Buffer.concat(parts);
}

export function readTar(archive: Buffer): TarEntry[] {
  const out: TarEntry[] = [];
  let at = 0;
  while (at + 512 <= archive.length) {
    const block = archive.subarray(at, at + 512);
    if (block.every((byte) => byte === 0)) break;
    const text = (from: number, size: number) => block.subarray(from, from + size).toString("utf8").replace(/\0.*$/s, "");
    const size = parseInt(text(124, 12).trim() || "0", 8);
    const prefix = text(345, 155);
    const name = (prefix ? prefix + "/" : "") + text(0, 100);
    const type = text(156, 1) || "0";
    at += 512;
    if (type === "0") out.push({ name, data: Buffer.from(archive.subarray(at, at + size)), mode: parseInt(text(100, 8).trim() || "600", 8) });
    at += Math.ceil(size / 512) * 512;
  }
  return out;
}

/** Every plain file under `root`, as tar entries named from `root`, leaving out the folders in `skip`. */
export function filesUnder(root: string, skip: string[] = []): TarEntry[] {
  const out: TarEntry[] = [];
  const walk = (dir: string, rel: string) => {
    let names: string[];
    try { names = fs.readdirSync(dir).sort(); } catch { return; }
    for (const name of names) {
      const full = path.join(dir, name);
      const key = rel ? `${rel}/${name}` : name;
      if (skip.includes(key)) continue;
      const stat = fs.lstatSync(full);
      if (stat.isDirectory()) walk(full, key);
      else if (stat.isFile() && !name.endsWith(".tmp")) out.push({ name: key, data: fs.readFileSync(full), mode: 0o600, mtime: stat.mtimeMs });
    }
  };
  walk(root, "");
  return out;
}
