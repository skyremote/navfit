// The Apple Health summaries the phones upload, written through the one atomic helper.
import fs from "node:fs";
import path from "node:path";
import { appleHealthSnapshot, type AppleHealthDay, type AppleHealthSnapshot } from "@navaigate/navfit-core/health-data";
import { writeFileAtomic } from "./atomic";

export function createAppleHealth(directory: string) {
  const file = path.join(directory, "apple-health-summaries.json");

  function snapshot(): AppleHealthSnapshot {
    try {
      return appleHealthSnapshot.parse(JSON.parse(fs.readFileSync(file, "utf8")));
    } catch { return null; }
  }

  function save(days: AppleHealthDay[]): AppleHealthSnapshot {
    const result = { importedAt: new Date().toISOString(), days };
    writeFileAtomic(file, JSON.stringify(result));
    return result;
  }

  return { file, snapshot, save };
}
