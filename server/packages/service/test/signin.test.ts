// The worker's daily sign-in check: `claude auth status --json` through the swappable runner,
// read tolerantly, reported to the app. Tests use made-up answers only; no Claude is run.
import { afterEach, describe, expect, it } from "vitest";
import { checkSignin, fakeRunner, loop, readSignin, type Runner } from "../src/worker";
import { makeService, tokens } from "./helpers";

let made: Array<ReturnType<typeof makeService>> = [];
afterEach(() => { for (const m of made) { m.service.stopTimers(); m.cleanup(); } made = []; });
const ran = (stdout: string, code = 0) => ({ code, stdout, stderr: "", timedOut: false });

describe("reading claude auth status", () => {
  it("keeps only the sign-in fields, and dates from Claude Code or the token file", () => {
    const got = readSignin(ran(JSON.stringify({ loggedIn: true, authMethod: "oauth_token", subscriptionType: "max", email: "someone@example.com", orgName: "Org", loginExpiresAt: "2027-11-30T09:00:00Z" })), null);
    expect(got).toEqual({ signedIn: true, method: "oauth_token", subscription: "max", expiresAt: "2027-11-30T09:00:00.000Z", note: null });
    expect(JSON.stringify(got)).not.toContain("example.com");
    const fileTime = Date.parse("2026-11-30T00:00:00Z");
    expect(readSignin(ran(JSON.stringify({ loggedIn: true, authMethod: "oauth_token", loginExpiresAt: null })), fileTime).expiresAt).toBe("2027-11-30T00:00:00.000Z");
    expect(readSignin(ran(JSON.stringify({ loggedIn: true, loginExpiresAt: 1_827_000_000 })), null).expiresAt).toBe(new Date(1_827_000_000_000).toISOString());
  });

  it("calls a clear loggedIn false signed out, and anything unreadable 'could not tell'", () => {
    expect(readSignin(ran(JSON.stringify({ loggedIn: false, authMethod: "none" })), null).signedIn).toBe(false);
    for (const run of [ran("not json"), ran(""), { ...ran(""), timedOut: true }, ran(JSON.stringify({ authMethod: "oauth_token" }))]) {
      const got = readSignin(run, null);
      expect(got.signedIn).toBeNull();
      expect(got.note).toBeTruthy();
    }
  });
});

describe("the check in the worker", () => {
  it("runs claude auth status with the sign-in in the child only, and tells the app", async () => {
    const m = makeService();
    made.push(m);
    const calls: Array<{ args: string[]; env: Record<string, string> }> = [];
    const runner: Runner = async (_c, args, _s, options) => { calls.push({ args, env: options.env }); return ran(JSON.stringify({ loggedIn: true, authMethod: "oauth_token", loginExpiresAt: "2026-12-05T00:00:00Z" })); };
    const report = await checkSignin({ app: "http://lan.test", token: tokens.worker, runner, promptsRoot: "/x", oauthToken: "made-up-oauth", env: { PATH: "/bin", ANTHROPIC_API_KEY: "never" }, fetch: m.lanFetch });
    expect(report.signedIn).toBe(true);
    expect(calls[0]!.args).toEqual(["auth", "status", "--json"]);
    expect(calls[0]!.env.CLAUDE_CODE_OAUTH_TOKEN).toBe("made-up-oauth");
    expect(calls[0]!.env.ANTHROPIC_API_KEY).toBeUndefined();
    const health = await (await m.lan("/healthz")).json();
    expect(health.worker.signedIn).toBe(true);
    expect(health.worker.warning).toMatch(/ends in/);
  });

  it("checks at the start of the loop, and a fake runner keeps its canned runs for jobs", async () => {
    const m = makeService();
    made.push(m);
    const fake = fakeRunner([ran("{}")]);
    const stop = new AbortController();
    const t = 0;
    const checks: string[] = [];
    const looping = loop({ app: "http://lan.test", token: tokens.worker, runner: fake, promptsRoot: "/x", fetch: async (url, init) => { if (String(url).endsWith("/worker/status")) checks.push(String(init.body)); if (checks.length >= 1) stop.abort(); return m.lanFetch(url, init); }, now: () => t }, stop.signal);
    await looping;
    expect(checks).toHaveLength(1);
    expect(JSON.parse(checks[0]!)).toMatchObject({ signedIn: null, method: "fake" });
    expect(fake.calls).toHaveLength(0);
  });
});
