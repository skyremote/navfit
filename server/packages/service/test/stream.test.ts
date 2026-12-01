// The stream-json answer of Claude Code 2.1.332: the parser takes the LAST "result" line and
// ignores every other line, and the real spawn runner survives a child that exits before reading its input.
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { describe, expect, it } from "vitest";
import { cannedAnswer, interpret, resultLine, runOnce, safeReason, spawnRunner, streamLines } from "../src/worker";
import { goodFood, makeService, tokens } from "./helpers";

describe("reading a stream-json answer", () => {
  it("takes the structured output from the last result line after system, assistant and other lines", () => {
    const stdout = streamLines(
      { type: "system", subtype: "hook_started", hook_id: "x" },
      { type: "system", subtype: "init", tools: [], model: "claude-sonnet-5-5" },
      { type: "assistant", message: { content: [{ type: "text", text: "thinking" }] } },
      { type: "rate_limit_event", rate_limit_info: {} },
      { type: "result", subtype: "success", is_error: false, result: "", structured_output: { stale: true } },
      { type: "user", message: {} },
      { type: "result", subtype: "success", is_error: false, result: "", structured_output: goodFood },
    ) + "not json at all\n";
    expect(resultLine(stdout)?.structured_output).toEqual(goodFood);
    expect(interpret({ code: 0, stdout, stderr: "", timedOut: false })).toEqual({ output: goodFood });
    expect(interpret(cannedAnswer(goodFood))).toEqual({ output: goodFood });
  });

  it("reads the StructuredOutput tool call when the result line has no structured_output", () => {
    const stdout = streamLines(
      { type: "system", subtype: "init", tools: ["StructuredOutput"] },
      { type: "assistant", message: { content: [{ type: "tool_use", id: "t1", name: "StructuredOutput", input: { stale: 1 } }] } },
      { type: "assistant", message: { content: [{ type: "text", text: "Done." }, { type: "tool_use", id: "t2", name: "StructuredOutput", input: goodFood }] } },
      { type: "result", subtype: "success", is_error: false, result: "Done." },
    );
    expect(interpret({ code: 0, stdout, stderr: "", timedOut: false })).toEqual({ output: goodFood });
  });

  it("falls back to the result text when there is no structured output", () => {
    const stdout = streamLines({ type: "system", subtype: "init" }, { type: "result", subtype: "success", is_error: false, result: JSON.stringify(goodFood) });
    expect(interpret({ code: 0, stdout, stderr: "", timedOut: false })).toEqual({ output: goodFood });
  });

  it("reads an error result by its words: allowance, sign-in, schema, other", () => {
    const run = (line: Record<string, unknown>, code = 1) => interpret({ code, stdout: streamLines({ type: "system", subtype: "init" }, { type: "result", ...line }), stderr: "", timedOut: false });
    expect(run({ subtype: "success", is_error: true, result: "Claude AI usage limit reached|1800000000" })).toMatchObject({ code: "allowance", resetAt: new Date(1_800_000_000_000).toISOString() });
    expect(run({ subtype: "error_during_execution", is_error: true, result: "API Error: 401 Invalid bearer token" })).toMatchObject({ code: "signin" });
    expect(run({ subtype: "error_max_structured_output_retries", is_error: true, result: "" })).toMatchObject({ code: "invalid" });
    expect(run({ subtype: "error_max_turns", is_error: false, errors: ["max turns"] }, 0)).toMatchObject({ code: "other", text: expect.stringContaining("error_max_turns") });
  });

  it("calls a run with no result line 'other', with the end of stderr and never a token", () => {
    const secret = "sk-ant-oat01-" + "A".repeat(60);
    const got = interpret({ code: 1, stdout: streamLines({ type: "system", subtype: "init" }), stderr: `starting\nError: --input-format=stream-json requires output-format=stream-json. token ${secret}\n`, timedOut: false });
    expect(got).toMatchObject({ code: "other" });
    expect("text" in got && got.text).toMatch(/No result from Claude Code \(exit 1\): .*requires output-format=stream-json/);
    expect(JSON.stringify(got)).not.toContain("AAAAAAAAAA");
    expect(interpret({ code: 0, stdout: "", stderr: "", timedOut: false })).toEqual({ code: "other", text: "No result from Claude Code (exit 0)." });
    expect(safeReason(`Authorization: Bearer abc.def ${"x".repeat(50)}`)).toBe("Authorization: Bearer [hidden] [hidden]");
  });
});

describe("the real spawn runner", () => {
  it("survives a child that exits before reading its input (EPIPE) and reports its stderr line", async () => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), "navfit-epipe-"));
    const child = path.join(dir, "quick-exit.mjs");
    fs.writeFileSync(child, 'process.stderr.write("Error: --input-format=stream-json requires output-format=stream-json.\\n"); process.exit(1);\n');
    // A large input, so the write is still going when the child has gone.
    const big = "x".repeat(4_000_000);
    const run = await spawnRunner(process.execPath, [child], big, { timeoutMs: 20_000, cwd: dir, env: { PATH: process.env.PATH ?? "" } });
    expect(run.code).toBe(1);
    expect(run.stderr).toMatch(/requires output-format=stream-json/);
    expect(interpret(run)).toMatchObject({ code: "other", text: expect.stringMatching(/requires output-format=stream-json/) });
    fs.rmSync(dir, { recursive: true, force: true });
  });

  it("resolves for a command that does not exist", async () => {
    const run = await spawnRunner("/nonexistent/claude", [], "input", { timeoutMs: 5000, cwd: os.tmpdir(), env: {} });
    expect(run.code).toBeNull();
    expect(run.stderr).toMatch(/Could not run \/nonexistent\/claude/);
  });

  it("a job whose child dies early fails with that reason, and the worker carries on", async () => {
    const m = makeService();
    try {
      await m.phone("/health/food", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ op: "add", text: "toast" }) });
      const dir = fs.mkdtempSync(path.join(os.tmpdir(), "navfit-epipe-"));
      const child = path.join(dir, "claude.mjs");
      fs.writeFileSync(child, 'process.stderr.write("Error: When using --print, --output-format=stream-json requires --verbose\\n"); process.exit(1);\n');
      const runner = (_c: string, _a: string[], stdin: string, o: { timeoutMs: number; cwd: string; env: Record<string, string> }) => spawnRunner(process.execPath, [child], stdin, o);
      const got = await runOnce({ app: "http://lan.test", token: tokens.worker, runner, promptsRoot: "/x", fetch: m.lanFetch, workDir: dir });
      expect(got).toBe("failed");
      const job = m.service.parts.jobs.read().jobs[0]!;
      expect(job.error).toMatchObject({ code: "other", text: expect.stringMatching(/requires --verbose/) });
      fs.rmSync(dir, { recursive: true, force: true });
    } finally { m.service.stopTimers(); m.cleanup(); }
  });
});
