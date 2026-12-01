// The pictures of described workouts (contract addendum 2): JPEG files in a folder of their own beside
// food-photos (data/describe-pictures, 0700; each file 0600), named <description id>-<position>.jpg. They
// are written when a description brings pictures, replaced or removed when it is sent again, deleted at
// once when it is withdrawn, and swept after 7 days. They never appear in the workouts store, the feed,
// the card or a log line. The nightly backup and the export take them as they take food-photos (the
// whole data folder but logs/).
import fs from "node:fs";
import path from "node:path";
import { pictureBase64 } from "@navaigate/navfit-core/workouts";
import { writeFileAtomic } from "./atomic";

export const picturesFolder = "describe-pictures";
export const pictureKeepMs = 7 * 86_400_000;

export function createPictureStore(dataRoot: string, options: { now?: () => number } = {}) {
  const dir = path.join(dataRoot, picturesFolder);
  const now = options.now ?? Date.now;
  const fileOf = (id: string, position: number) => path.join(dir, `${id}-${position}.jpg`);
  /** The files of one description, by their names (an id never holds a slash: the contract's id rule). */
  const filesOf = (id: string) => {
    if (!id || id.includes("/") || id.includes("\\")) return [];
    let names: string[];
    try { names = fs.readdirSync(dir); } catch { return []; }
    return names.filter((name) => { const hit = /^(.+)-(\d+)\.jpg$/.exec(name); return !!hit && hit[1] === id; });
  };

  /** Deletes every picture of one description. Returns how many files went. */
  function remove(id: string) {
    let gone = 0;
    for (const name of filesOf(id)) { try { fs.rmSync(path.join(dir, name)); gone += 1; } catch { /* already gone */ } }
    return gone;
  }

  /** Replaces a description's pictures with these (base64, checked before), in order from 1. */
  function write(id: string, pictures: string[]) {
    fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
    fs.chmodSync(dir, 0o700);
    remove(id);
    pictures.forEach((picture, i) => writeFileAtomic(fileOf(id, i + 1), Buffer.from(pictureBase64(picture), "base64")));
  }

  /** True when all `count` pictures of a description are still kept. */
  const has = (id: string, count: number) => count > 0 && Array.from({ length: count }, (_, i) => fs.existsSync(fileOf(id, i + 1))).every(Boolean);

  /** The pictures as base64, in order, or null when one is no longer kept. */
  function read(id: string, count: number): string[] | null {
    const out: string[] = [];
    for (let i = 1; i <= count; i++) {
      try { out.push(fs.readFileSync(fileOf(id, i)).toString("base64")); } catch { return null; }
    }
    return out;
  }

  /**
   * Deletes pictures older than 7 days, and any whose description is gone or withdrawn (`stillWanted`
   * says no). Returns how many files went.
   */
  function sweep(stillWanted: (id: string) => boolean = () => true) {
    let names: string[];
    try { names = fs.readdirSync(dir); } catch { return 0; }
    const cutoff = now() - pictureKeepMs;
    // A file of a description the store does not know yet may be one being written right now: such a
    // file goes only once it is ten minutes old.
    const settled = now() - 10 * 60_000;
    let gone = 0;
    for (const name of names) {
      const hit = /^(.+)-(\d+)\.jpg$/.exec(name);
      const full = path.join(dir, name);
      let mtime: number;
      try { mtime = fs.statSync(full).mtimeMs; } catch { continue; }
      if (mtime < cutoff || (hit && mtime < settled && !stillWanted(hit[1]!))) {
        try { fs.rmSync(full); gone += 1; } catch { /* already gone */ }
      }
    }
    return gone;
  }

  return { dir, write, remove, has, read, sweep, filesOf };
}
export type PictureStore = ReturnType<typeof createPictureStore>;
