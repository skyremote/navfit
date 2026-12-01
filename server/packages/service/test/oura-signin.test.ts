// The Oura sign-in with the user's own Oura developer app: the keys and the redirect address in oura.env,
// /oura/connect on the LAN listener only, and /oura/callback on both. Made-up keys and a fake Oura only.
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { afterEach, describe, expect, it } from "vitest";
import { createOura, validRedirect } from "../src/oura";
import { makeService } from "./helpers";

const made: Array<{ cleanup(): void }> = [];
afterEach(() => { for (const m of made.splice(0)) m.cleanup(); });

const keys = (redirect: string) => `OURA_CLIENT_ID=made-up-client-id\nOURA_CLIENT_SECRET=made-up-client-secret\nOURA_REDIRECT_URI=${redirect}\n`;

function ouraDir(env: string) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "navfit-oura-"));
  made.push({ cleanup: () => fs.rmSync(dir, { recursive: true, force: true }) });
  fs.writeFileSync(path.join(dir, "oura.env"), env, { mode: 0o600 });
  return dir;
}

describe("the redirect address", () => {
  it("is https and ends in /oura/callback, or http on this machine only", () => {
    expect(validRedirect(new URL("https://navfit.example.com/oura/callback"))).toBe(true);
    expect(validRedirect(new URL("https://navfit.example.com:8443/oura/callback"))).toBe(true);
    expect(validRedirect(new URL("http://localhost:8091/oura/callback"))).toBe(true);
    expect(validRedirect(new URL("http://127.0.0.1:8091/oura/callback"))).toBe(true);
    expect(validRedirect(new URL("http://navfit.example.com/oura/callback"))).toBe(false);
    expect(validRedirect(new URL("http://192.0.2.10:8091/oura/callback"))).toBe(false);
    expect(validRedirect(new URL("https://navfit.example.com/callback"))).toBe(false);
    expect(validRedirect(new URL("https://navfit.example.com/oura/callback?x=1"))).toBe(false);
    expect(validRedirect(new URL("https://user:pass@navfit.example.com/oura/callback"))).toBe(false);
  });
});

describe("the sign-in itself", () => {
  it("sends the user to Oura with their own app, then trades the code for tokens and keeps them", async () => {
    const dir = ouraDir(keys("https://navfit.example.com/oura/callback"));
    const calls: Array<{ url: string; body: string }> = [];
    const fake = (async (url: string | URL, init?: RequestInit) => {
      calls.push({ url: String(url), body: String(init?.body ?? "") });
      return new Response(JSON.stringify({ access_token: "made-up-access", refresh_token: "made-up-refresh", expires_in: 86_400 }), { status: 200, headers: { "content-type": "application/json" } });
    }) as typeof fetch;
    const oura = createOura(dir, fake);
    const go = new URL(oura.start().url);
    expect(go.origin + go.pathname).toBe("https://cloud.ouraring.com/oauth/authorize");
    expect(go.searchParams.get("client_id")).toBe("made-up-client-id");
    expect(go.searchParams.get("redirect_uri")).toBe("https://navfit.example.com/oura/callback");
    expect(go.searchParams.get("scope")).toBe("daily");
    expect(go.searchParams.get("code_challenge_method")).toBe("S256");
    const state = go.searchParams.get("state")!;

    const wrong = await oura.callback(`https://navfit.example.com/oura/callback?state=not-it&code=abc`);
    expect(wrong.status).toBe(400);
    expect(calls).toHaveLength(0);

    // A fresh start gives a fresh state; the code is traded only for the pending one.
    const again = new URL(oura.start().url).searchParams.get("state")!;
    expect(again).not.toBe(state);
    const done = await oura.callback(`https://navfit.example.com/oura/callback?state=${again}&code=made-up-code`);
    expect(done.status).toBe(200);
    expect(await done.text()).toMatch(/Oura is connected/);
    expect(calls).toHaveLength(1);
    expect(calls[0]!.url).toBe("https://api.ouraring.com/oauth/token");
    const sent = new URLSearchParams(calls[0]!.body);
    expect(sent.get("grant_type")).toBe("authorization_code");
    expect(sent.get("redirect_uri")).toBe("https://navfit.example.com/oura/callback");
    expect(sent.get("client_id")).toBe("made-up-client-id");
    expect(sent.get("code_verifier")).toBeTruthy();
    const saved = JSON.parse(fs.readFileSync(path.join(dir, "oura.tokens.json"), "utf8"));
    expect(saved).toMatchObject({ access_token: "made-up-access", refresh_token: "made-up-refresh", clientId: "made-up-client-id" });
  });

  it("will not start without a valid redirect address in oura.env", () => {
    expect(() => createOura(ouraDir(keys("https://navfit.example.com/somewhere-else"))).start()).toThrow(/OURA_REDIRECT_URI/);
    expect(() => createOura(ouraDir("OURA_CLIENT_ID=a\nOURA_CLIENT_SECRET=b\n")).start()).toThrow(/OURA_REDIRECT_URI/);
  });
});

describe("the routes", () => {
  it("with Oura off: connect says so on the LAN, and neither route exists on the public listener", async () => {
    const m = makeService();
    made.push(m);
    const lan = await m.lan("/oura/connect");
    expect(lan.status).toBe(409);
    expect((await lan.json()).error).toMatch(/NAVFIT_OURA=on/);
    expect((await m.pub("/oura/connect")).status).toBe(404);
    expect((await m.pub("/oura/callback?state=x&code=y")).status).toBe(404);
  });

  it("with Oura on: connect redirects to Oura from the LAN only, and the callback checks the state on both", async () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), "navfit-test-"));
    fs.mkdirSync(path.join(root, "data", "oura"), { recursive: true, mode: 0o700 });
    fs.writeFileSync(path.join(root, "data", "oura", "oura.env"), keys("https://navfit.example.com/oura/callback"), { mode: 0o600 });
    const m = makeService({ root, env: { NAVFIT_OURA: "on", NAVFIT_INSTANCE: "oura-signin-test" } });
    made.push({ cleanup: () => { m.service.stopTimers(); m.cleanup(); } });
    const go = await m.lan("/oura/connect");
    expect(go.status).toBe(302);
    const to = new URL(go.headers.get("location")!);
    expect(to.hostname).toBe("cloud.ouraring.com");
    expect(to.searchParams.get("redirect_uri")).toBe("https://navfit.example.com/oura/callback");
    expect((await m.pub("/oura/connect")).status).toBe(404);
    // A callback with the wrong state is refused on either listener, and nothing is asked of Oura.
    expect((await m.pub("/oura/callback?state=wrong&code=x")).status).toBe(400);
    expect((await m.lan("/oura/callback?state=wrong&code=x")).status).toBe(400);
    expect(fs.existsSync(path.join(root, "data", "oura", "oura.tokens.json"))).toBe(false);
  });
});
