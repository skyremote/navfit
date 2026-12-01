// Bundles the app and the worker into packages/service/dist (one file each, ESM, for Node 24), so the
// image needs no TypeScript at run time. The prompts stay beside it in packages/service/prompts.
import { build } from "esbuild";
import { fileURLToPath } from "node:url";
import path from "node:path";

const root = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const service = path.join(root, "packages", "service");
await build({
  entryPoints: { service: path.join(service, "src", "main.ts"), worker: path.join(service, "src", "worker-main.ts"), "worker-test": path.join(service, "src", "worker-test-main.ts") },
  outdir: path.join(service, "dist"),
  outExtension: { ".js": ".mjs" },
  bundle: true,
  platform: "node",
  format: "esm",
  target: "node24",
  sourcemap: true,
  legalComments: "none",
  banner: { js: "import { createRequire as __navfitRequire } from 'node:module'; const require = __navfitRequire(import.meta.url);" },
  logLevel: "info",
});
