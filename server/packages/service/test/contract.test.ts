// The workouts contract (schema 1) through the service's own listener: the three example files round trip.
import { afterEach, describe, expect, it } from "vitest";
import upload from "./ported/tests/fixtures/navfit-workouts/example-upload.json";
import uploadReply from "./ported/tests/fixtures/navfit-workouts/example-upload-reply.json";
import feed from "./ported/tests/fixtures/navfit-workouts/example-feed.json";
import { makeService } from "./helpers";

let made: ReturnType<typeof makeService> | null = null;
afterEach(() => { made?.cleanup(); made = null; });
const post = (m: ReturnType<typeof makeService>, body: unknown) => m.phone("/health/workouts", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body) });

describe("the workouts contract through the service", () => {
  it("an upload to an empty store gives the example reply, and a GET after 0 gives the example feed", async () => {
    made = makeService();
    const reply = await post(made, upload);
    expect(reply.status).toBe(200);
    expect(await reply.json()).toEqual(uploadReply);
    const got = await made.phone("/health/workouts?after=0");
    expect(await got.json()).toEqual(feed);
    // Sending the feed's records back changes nothing: every id is kept.
    const again = await (await post(made, { schema: 1, exercises: feed.exercises, plans: feed.plans, sessions: feed.sessions })).json();
    expect(again).toMatchObject({ rev: feed.rev, accepted: { exercises: 0, plans: 0, sessions: 0 } });
    expect(again.kept.sort()).toEqual([...feed.exercises, ...feed.plans, ...feed.sessions].map((r) => r.id).sort());
    expect(await (await made.phone(`/health/workouts?after=${feed.rev}`)).json()).toEqual({ ok: true, schema: 1, rev: feed.rev, exercises: [], plans: [], sessions: [] });
  });
});
