// The worker's guard against API keys, its command line, and how it reads Claude Code's answers. The
// built worker program is started for real to show it refuses to start. Claude is never called.
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { build } from "esbuild";
import { beforeAll, describe, expect, it } from "vitest";
import { apiKeyProblem, cannedAnswer, cannedError, childEnv, claudeArgs, interpret, settingsFiles, streamLines } from "../src/worker";

const temp = () => fs.mkdtempSync(path.join(os.tmpdir(), "navfit-worker-"));

describe("the worker refuses anything that could use an API key", () => {
  it("refuses ANTHROPIC_API_KEY and ANTHROPIC_AUTH_TOKEN, even when empty", () => {
    expect(apiKeyProblem({ ANTHROPIC_API_KEY: "sk-made-up" }, [])).toMatch(/ANTHROPIC_API_KEY is set/);
    expect(apiKeyProblem({ ANTHROPIC_AUTH_TOKEN: "" }, [])).toMatch(/ANTHROPIC_AUTH_TOKEN is set/);
    expect(apiKeyProblem({ PATH: "/usr/bin" }, [])).toBeNull();
  });

  it("refuses ANTHROPIC_BASE_URL, in the environment or in a settings file, even when empty", () => {
    expect(apiKeyProblem({ ANTHROPIC_BASE_URL: "http://elsewhere.test" }, [])).toMatch(/ANTHROPIC_BASE_URL is set/);
    expect(apiKeyProblem({ ANTHROPIC_BASE_URL: "" }, [])).toMatch(/ANTHROPIC_BASE_URL is set/);
    const dir = temp();
    const file = path.join(dir, "settings.json");
    fs.writeFileSync(file, JSON.stringify({ env: { ANTHROPIC_BASE_URL: "http://elsewhere.test" } }));
    expect(apiKeyProblem({}, [file])).toMatch(/sets ANTHROPIC_BASE_URL/);
    fs.rmSync(dir, { recursive: true, force: true });
  });

  it("refuses an apiKeyHelper or a key in any settings file Claude Code reads", () => {
    const dir = temp();
    const config = path.join(dir, "config");
    fs.mkdirSync(config);
    const files = settingsFiles({ HOME: dir, CLAUDE_CONFIG_DIR: config }, dir);
    expect(files).toContain(path.join(config, "settings.json"));
    expect(files).toContain("/etc/claude-code/managed-settings.json");
    expect(apiKeyProblem({}, files)).toBeNull();
    fs.writeFileSync(path.join(config, "settings.json"), JSON.stringify({ apiKeyHelper: "/bin/echo made-up" }));
    expect(apiKeyProblem({}, files)).toMatch(/sets apiKeyHelper/);
    fs.writeFileSync(path.join(config, "settings.json"), JSON.stringify({ env: { ANTHROPIC_API_KEY: "made-up" } }));
    expect(apiKeyProblem({}, files)).toMatch(/sets ANTHROPIC_API_KEY/);
    fs.writeFileSync(path.join(config, "settings.json"), "{ not json, but \"apiKeyHelper\": here");
    expect(apiKeyProblem({}, files)).toMatch(/apiKeyHelper/);
    fs.rmSync(dir, { recursive: true, force: true });
  });

  it("never passes an API key or anything else unlisted to the child", () => {
    const env = childEnv({ PATH: "/usr/bin", HOME: "/work", ANTHROPIC_API_KEY: "made-up", ANTHROPIC_BASE_URL: "http://elsewhere", SECRET: "x" }, "made-up-oauth");
    expect(env).toEqual({ PATH: "/usr/bin", HOME: "/work", CLAUDE_CODE_OAUTH_TOKEN: "made-up-oauth", CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC: "1" });
  });

  describe("the built worker program", () => {
    let bundle: string;
    beforeAll(async () => {
      const out = temp();
      bundle = path.join(out, "worker.mjs");
      await build({ entryPoints: [path.join(__dirname, "..", "src", "worker-main.ts")], outfile: bundle, bundle: true, platform: "node", format: "esm", target: "node24", logLevel: "silent" });
    });
    const run = (env: Record<string, string>) => spawnSync(process.execPath, [bundle], { env: { PATH: process.env.PATH ?? "", ...env }, encoding: "utf8", timeout: 20_000 });

    it("refuses to start with ANTHROPIC_API_KEY set", () => {
      const got = run({ HOME: temp(), ANTHROPIC_API_KEY: "made-up" });
      expect(got.status).toBe(2);
      expect(got.stdout).toMatch(/Refusing to start: ANTHROPIC_API_KEY is set/);
    });

    it("refuses to start with ANTHROPIC_BASE_URL set", () => {
      const got = run({ HOME: temp(), ANTHROPIC_BASE_URL: "http://elsewhere.test" });
      expect(got.status).toBe(2);
      expect(got.stdout).toMatch(/Refusing to start: ANTHROPIC_BASE_URL is set/);
    });

    it("refuses to start with ANTHROPIC_AUTH_TOKEN set", () => {
      const got = run({ HOME: temp(), ANTHROPIC_AUTH_TOKEN: "made-up" });
      expect(got.status).toBe(2);
      expect(got.stdout).toMatch(/ANTHROPIC_AUTH_TOKEN is set/);
    });

    it("refuses to start with an apiKeyHelper in its settings", () => {
      const home = temp();
      fs.mkdirSync(path.join(home, ".claude"));
      fs.writeFileSync(path.join(home, ".claude", "settings.json"), JSON.stringify({ apiKeyHelper: "/bin/true" }));
      const got = run({ HOME: home, NAVFIT_WORK_DIR: path.join(home, "work") });
      expect(got.status).toBe(2);
      expect(got.stdout).toMatch(/sets apiKeyHelper/);
    });

    it("refuses to start without its own token or without a Claude sign-in", () => {
      const home = temp();
      expect(run({ HOME: home, NAVFIT_WORK_DIR: path.join(home, "w"), NAVFIT_WORKER_TOKEN_FILE: path.join(home, "none") }).stdout).toMatch(/no worker token/);
      fs.writeFileSync(path.join(home, "worker.token"), "made-up-worker-token-0123456789abcdef");
      expect(run({ HOME: home, NAVFIT_WORK_DIR: path.join(home, "w"), NAVFIT_WORKER_TOKEN_FILE: path.join(home, "worker.token"), NAVFIT_CLAUDE_TOKEN_FILE: path.join(home, "none") }).stdout).toMatch(/no Claude sign-in token/);
    });
  });
});

describe("the command line and the answers", () => {
  it("is the fixed command, with the stream-json output and --verbose Claude Code 2.1.332 requires", () => {
    const args = claudeArgs("food", "/app/prompts");
    const schema = args[args.indexOf("--json-schema") + 1]!;
    expect(JSON.parse(schema)).toMatchObject({ type: "object", required: expect.arrayContaining(["items", "confidence", "note"]) });
    // Claude Code 2.1.332 refuses a schema that names draft 2020-12.
    expect(JSON.parse(schema).$schema).toBeUndefined();
    expect(JSON.parse(args[args.indexOf("--json-schema") + 1]!)).not.toHaveProperty("$schema");
    expect(args).toEqual([
      "-p", "--model", "claude-sonnet-5-5", "--verbose", "--input-format", "stream-json", "--output-format", "stream-json",
      "--json-schema", schema, "--system-prompt-file", "/app/prompts/food.md", "--tools", "",
      "--strict-mcp-config", "--disable-slash-commands", "--permission-mode", "dontAsk",
      "--permission-prompts", "none", "--no-session-persistence",
    ]);
    expect(claudeArgs("summary", "/app/prompts")).toContain("/app/prompts/summary.md");
  });

  it("reads success, the allowance, the sign-in, a timeout and a non-JSON answer", () => {
    expect(interpret(cannedAnswer({ a: 1 }))).toEqual({ output: { a: 1 } });
    expect(interpret({ code: 0, stderr: "", timedOut: false, stdout: streamLines({ type: "system", subtype: "init" }, { type: "result", subtype: "success", is_error: false, result: "{\"b\":2}" }) })).toEqual({ output: { b: 2 } });
    expect(interpret(cannedError("Claude AI usage limit reached|1800000000")))
      .toEqual({ code: "allowance", text: "Claude AI usage limit reached|1800000000", resetAt: new Date(1_800_000_000_000).toISOString() });
    expect(interpret({ code: 1, stderr: "Invalid bearer token", stdout: "", timedOut: false })).toMatchObject({ code: "signin" });
    expect(interpret({ code: 1, stderr: "Credit balance is too low", stdout: "", timedOut: false })).toMatchObject({ code: "signin" });
    expect(interpret({ code: null, stderr: "", stdout: "", timedOut: true })).toMatchObject({ code: "timeout" });
    expect(interpret({ code: 0, stderr: "", timedOut: false, stdout: streamLines({ type: "result", subtype: "success", is_error: false, result: "Here are the figures." }) })).toMatchObject({ code: "invalid" });
    expect(interpret({ code: 1, stderr: "segfault", stdout: "", timedOut: false })).toMatchObject({ code: "other" });
  });
});
