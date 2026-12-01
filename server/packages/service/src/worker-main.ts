// The worker container's entry point. Settings:
//   NAVFIT_APP            the app's LAN address (default http://app:8091)
//   NAVFIT_WORKER_TOKEN_FILE   the worker token (default /run/secrets/worker.token)
//   NAVFIT_CLAUDE_TOKEN_FILE   the subscription sign-in from `claude setup-token` (default /run/secrets/claude.oauth)
//   NAVFIT_PROMPTS        the prompts folder (default: the image's prompts)
//   NAVFIT_MODEL          the model (default claude-sonnet-5-5)
//   NAVFIT_WORKER_RUNNER  "claude" (default) or "fake" for tests and the local demo, which answers from
//                         NAVFIT_FAKE_OUTPUTS (a JSON list of runs, or one list per kind: { "food": [...],
//                         "workout": [...] }) and never calls Claude.
import fs from "node:fs";
import path from "node:path";
import { apiKeyProblem, fakeRunner, loop, settingsFiles, spawnRunner, type FakeOutputs } from "./worker";

const env = process.env;
const say = (message: string) => console.log(JSON.stringify({ time: new Date().toISOString(), worker: true, message }));
const workDir = env.NAVFIT_WORK_DIR ?? "/work";

const problem = apiKeyProblem(env, settingsFiles(env, workDir));
if (problem) {
  say(`Refusing to start: ${problem}`);
  process.exit(2);
}
const readSecret = (file: string) => { try { return fs.readFileSync(file, "utf8").trim(); } catch { return null; } };
const token = readSecret(env.NAVFIT_WORKER_TOKEN_FILE ?? "/run/secrets/worker.token");
if (!token) { say("Refusing to start: no worker token."); process.exit(2); }
const fake = env.NAVFIT_WORKER_RUNNER === "fake";
const claudeFile = env.NAVFIT_CLAUDE_TOKEN_FILE ?? "/run/secrets/claude.oauth";
const oauthToken = fake ? null : readSecret(claudeFile);
// The sign-in's end, when Claude Code does not say: the file's own time (when you saved the token) plus a year.
const tokenFileTime = (() => { try { return fs.statSync(claudeFile).mtimeMs; } catch { return null; } })();
if (!fake && !oauthToken) { say("Refusing to start: no Claude sign-in token."); process.exit(2); }
const runner = fake ? fakeRunner(JSON.parse(fs.readFileSync(env.NAVFIT_FAKE_OUTPUTS ?? "", "utf8")) as FakeOutputs) : spawnRunner;
fs.mkdirSync(workDir, { recursive: true, mode: 0o700 });

const stop = new AbortController();
process.on("SIGTERM", () => stop.abort());
process.on("SIGINT", () => stop.abort());
say(`Worker started (${fake ? "fake runner, no Claude" : "claude"}), asking ${env.NAVFIT_APP ?? "http://app:8091"}.`);
await loop({
  app: env.NAVFIT_APP ?? "http://app:8091", token, runner, oauthToken, workDir, env,
  promptsRoot: path.resolve(env.NAVFIT_PROMPTS ?? path.join(import.meta.dirname ?? ".", "..", "prompts")),
  model: env.NAVFIT_MODEL, log: say, tokenFileTime: fake ? null : tokenFileTime,
}, stop.signal);
say("Worker stopped.");
