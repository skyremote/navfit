// Core must stay usable in a browser (a dashboard) and in the service: zod is its only dependency, and
// no file in it imports a Node built-in or anything outside the package.
import fs from "node:fs";
import path from "node:path";
import { describe, expect, it } from "vitest";
import pkg from "../package.json";

const src = path.join(__dirname, "..", "src");

describe("navfit-core stays pure", () => {
  it("depends on zod only", () => {
    expect(Object.keys(pkg.dependencies)).toEqual(["zod"]);
  });

  it("imports nothing but zod and its own files", () => {
    for (const name of fs.readdirSync(src).filter((f) => f.endsWith(".ts"))) {
      const text = fs.readFileSync(path.join(src, name), "utf8");
      const targets = [...text.matchAll(/from\s+"([^"]+)"/g)].map((m) => m[1]!);
      for (const target of targets) expect(target === "zod" || target.startsWith("./"), `${name} imports ${target}`).toBe(true);
      expect(/\b(process|Buffer|require)\b\s*[.(]/.test(text), `${name} uses a Node global`).toBe(false);
    }
  });
});
