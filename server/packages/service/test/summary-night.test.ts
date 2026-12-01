// A summary follows the night it describes. A ring can sync part of a night by midnight, and Oura files an
// evening bedtime under the next day, so at 00:00 a score for the new day can already be there: words written
// then ("Sleep was only 3h 5m") would still stand at breakfast beside a Sleep page of 7h 19m and a Recovery
// ring of 88 (the words said 72), because only a new workout wrote them again. Now each version keeps the two numbers it was written from, a
// night that moves on takes its words down at once and writes them again, and no answer carries words
// from a night that has since changed.
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { afterEach, describe, expect, it, vi } from "vitest";
import {
  basisMoved, basisTolerance, matching, nightBasis, outdated, summaryBasis, summaryDue, summaryFacts, summaryLimit,
  type SummaryBasis, type SummaryFacts, type SummaryLog, type SummaryVersion,
} from "@navaigate/navfit-core/summary";
import { createSummary, createSummaryStore } from "../src/summary";
import type { OuraSource } from "../src/service";
import { cannedAnswer, fakeRunner, runOnce, type RunResult } from "../src/worker";
import { makeService, tokens } from "./helpers";

const today = "2026-12-01";
/** A made-up morning: what a summary is written from at 00:00:20, and the night as it stands at 06:36. */
const atMidnight = { recovery: { value: 72, band: "Good", coverage: "Based on 5 of 5 signals, ring" }, sleep: { asleep: "3h 5m", score: null } };
const afterWaking = { recovery: { value: 88, band: "Excellent", coverage: "Based on 5 of 5 signals, ring" }, sleep: { asleep: "7h 19m", score: 64 } };
const facts = (change: Partial<SummaryFacts> = {}): SummaryFacts => ({
  day: today, ...atMidnight,
  parts: [{ signal: "Heart rate variability", lastNight: "31 ms", usual: "27 ms", effect: "Lifted the score" }],
  week: { count: "This week: 2 nights Good or better, 1 Fair. 4 nights have no score.", lines: [] },
  strainSoFar: 0, steps: null, workouts: { count: 0, minutes: 0 }, food: null, morning: null,
  ...change,
});
const shortNight = { title: "Good score, very short night", text: "Recovery is 72, helped by heart rate variability of 31 ms against a usual 27 ms. But Sleep was only 3h 5m, so keep training light today and aim for an early night." };
const fullNight = { title: "A strong, long night", text: "Recovery is 88 after 7h 19m of Sleep, with heart rate variability of 31 ms against a usual 27 ms. A solid session fits today, and an early night keeps it going." };
const version = (basis: SummaryBasis | undefined, change: Partial<SummaryVersion> = {}): SummaryVersion =>
  ({ at: "2026-11-30T23:00:20.000Z", kind: "morning", title: "t", text: "x", ms: 6_000, workouts: 0, ...(basis ? { basis } : {}), ...change });
const log = (change: Partial<SummaryLog> = {}): SummaryLog => ({ days: {}, starts: {}, pending: null, ...change });

describe("a summary follows the night: the rule", () => {
  it("reads last night's two numbers from the facts, and null where there are none", () => {
    expect(summaryBasis(facts())).toEqual({ recovery: 72, asleepMinutes: 185 });
    expect(summaryBasis(facts(afterWaking))).toEqual({ recovery: 88, asleepMinutes: 439 });
    expect(summaryBasis(facts({ recovery: null, sleep: { asleep: null, score: null } }))).toEqual({ recovery: null, asleepMinutes: null });
  });

  it("counts a move of 10 minutes asleep or 3 points of Recovery, never a missing number, never a version without its numbers", () => {
    expect(basisTolerance).toEqual({ recovery: 3, asleepMinutes: 10 });
    const written = { recovery: 72, asleepMinutes: 185 };
    expect(basisMoved(written, { recovery: 72, asleepMinutes: 185 })).toBe(false);
    expect(basisMoved(written, { recovery: 74, asleepMinutes: 194 })).toBe(false);
    expect(basisMoved(written, { recovery: 75, asleepMinutes: 185 })).toBe(true);
    expect(basisMoved(written, { recovery: 69, asleepMinutes: 185 })).toBe(true);
    expect(basisMoved(written, { recovery: 72, asleepMinutes: 195 })).toBe(true);
    expect(basisMoved(written, { recovery: 72, asleepMinutes: 175 })).toBe(true);
    // The whole night.
    expect(basisMoved(written, { recovery: 88, asleepMinutes: 439 })).toBe(true);
    // A number that cannot be read now is not a move.
    expect(basisMoved(written, { recovery: null, asleepMinutes: null })).toBe(false);
    expect(basisMoved({ recovery: null, asleepMinutes: null }, { recovery: 88, asleepMinutes: 439 })).toBe(false);
    expect(basisMoved(written, { recovery: null, asleepMinutes: 439 })).toBe(true);
    // Written before versions kept their numbers: never judged.
    expect(basisMoved(undefined, { recovery: 88, asleepMinutes: 439 })).toBe(false);
  });

  it("writes the day's summary again, of the same kind, once the night has moved on", () => {
    const now = Date.parse("2026-12-01T05:36:00Z");
    const early = version({ recovery: 72, asleepMinutes: 185 });
    // Nothing new while the night stays as it was.
    expect(summaryDue(log({ days: { [today]: [early] } }), facts(), now)).toBeNull();
    // The full night arrives.
    expect(summaryDue(log({ days: { [today]: [early] } }), facts(afterWaking), now)).toBe("morning");
    expect(outdated(log({ days: { [today]: [early] } }), facts(afterWaking))).toEqual([early]);
    // After a workout, the later version is the one written again.
    const later = version({ recovery: 72, asleepMinutes: 185 }, { kind: "workout", workouts: 1, at: "2026-12-01T03:00:00.000Z" });
    expect(summaryDue(log({ days: { [today]: [early, later] } }), facts({ ...afterWaking, workouts: { count: 1, minutes: 30 } }), now)).toBe("workout");
    // A version that already matches the night stands: only the one left behind is outdated, and nothing is due.
    const fresh = version({ recovery: 88, asleepMinutes: 439 }, { kind: "workout", workouts: 1, at: "2026-12-01T03:30:00.000Z" });
    const mixed = log({ days: { [today]: [early, fresh] } });
    expect(summaryDue(mixed, facts({ ...afterWaking, workouts: { count: 1, minutes: 30 } }), now)).toBeNull();
    expect(outdated(mixed, facts(afterWaking))).toEqual([early]);
    expect(matching(mixed.days[today], summaryBasis(facts(afterWaking)))).toEqual([fresh]);
    // A new workout still starts one, counted from the version that matches.
    expect(summaryDue(mixed, facts({ ...afterWaking, workouts: { count: 2, minutes: 60 } }), now)).toBe("workout");
  });

  it("leaves alone a version without its numbers, a night with no score now, and a day at its limit", () => {
    const now = Date.parse("2026-12-01T05:36:00Z");
    const old = version(undefined);
    expect(summaryDue(log({ days: { [today]: [old] } }), facts(afterWaking), now)).toBeNull();
    expect(outdated(log({ days: { [today]: [old] } }), facts(afterWaking))).toEqual([]);
    const early = version({ recovery: 72, asleepMinutes: 185 });
    expect(outdated(log({ days: { [today]: [early] } }), facts({ recovery: null, sleep: afterWaking.sleep }))).toEqual([]);
    expect(summaryDue(log({ days: { [today]: [early] }, starts: { [today]: summaryLimit } }), facts(afterWaking), now)).toBeNull();
    // A withdrawn version is never counted either way.
    expect(outdated(log({ days: { [today]: [{ ...early, withdrawn: "2026-12-01T03:00:00.000Z" }] } }), facts(afterWaking))).toEqual([]);
  });
});

describe("a summary follows the night: the store", () => {
  const setup = (at = "2026-11-30T23:00:05.000Z") => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), "navfit-summary-night-"));
    const store = createSummaryStore(dir);
    let clock = Date.parse(at);
    const started: string[] = [];
    const summary = createSummary(store, { start: async (id) => { started.push(id); return `job-${started.length}`; }, remove: async () => {} }, { now: () => clock });
    return { dir, store, summary, started, at: (iso: string) => { clock = Date.parse(iso); }, done: () => fs.rmSync(dir, { recursive: true, force: true }) };
  };

  it("a made-up morning: written from 3h 5m at midnight, taken down and written again when the 7h 19m night arrives", async () => {
    const t = setup();
    expect((await t.summary.check(facts())).started).toBe("morning");
    expect(t.store.read().pending!.basis).toEqual({ recovery: 72, asleepMinutes: 185 });
    t.at("2026-11-30T23:00:20.000Z");
    const first = await t.summary.result(t.store.read().pending!.id, shortNight);
    expect(first.basis).toEqual({ recovery: 72, asleepMinutes: 185 });
    // The night stays as it was for hours: nothing new, nothing taken down.
    t.at("2026-12-01T01:30:00.000Z");
    expect(await t.summary.check(facts())).toEqual({ started: null, reason: "Nothing new since the last summary." });
    expect(t.summary.day(today).map((v) => v.title)).toEqual(["Good score, very short night"]);

    // 06:36: the ring has synced the whole night.
    t.at("2026-12-01T05:36:09.000Z");
    expect((await t.summary.check(facts(afterWaking))).started).toBe("morning");
    // The old words are gone at once (kept on disk, marked), before the new ones exist.
    expect(t.store.read().days[today]![0]).toMatchObject({ title: "Good score, very short night", withdrawn: "2026-12-01T05:36:09.000Z" });
    expect(t.summary.day(today)).toEqual([]);
    expect(t.summary.all()).toEqual({});
    expect(t.store.read().starts[today]).toBe(2);
    t.at("2026-12-01T05:36:50.000Z");
    await t.summary.result(t.store.read().pending!.id, fullNight);
    expect(t.summary.day(today)).toMatchObject([{ kind: "morning", title: "A strong, long night", basis: { recovery: 88, asleepMinutes: 439 } }]);
    // And it stands.
    t.at("2026-12-01T05:42:00.000Z");
    expect((await t.summary.check(facts(afterWaking))).started).toBeNull();
    expect(t.started).toHaveLength(2);
    t.done();
  });

  it("takes outdated words down even when the day's three are used up, and when a summary is still being written", async () => {
    const t = setup();
    await t.summary.check(facts());
    await t.summary.result(t.store.read().pending!.id, shortNight);
    await t.store.change((kept) => ({ log: { ...kept, starts: { [today]: summaryLimit } }, value: null }));
    t.at("2026-12-01T05:36:09.000Z");
    expect(await t.summary.check(facts(afterWaking))).toEqual({ started: null, reason: "Three summaries already today." });
    expect(t.summary.day(today)).toEqual([]);
    expect(t.store.read().days[today]![0]!.withdrawn).toBe("2026-12-01T05:36:09.000Z");
    expect(t.started).toHaveLength(1);
    t.done();

    // A summary whose chat started before the night changed keeps the numbers it started from, so it is seen as outdated.
    const u = setup();
    await u.summary.check(facts());
    const pending = u.store.read().pending!;
    u.at("2026-11-30T23:00:20.000Z");
    expect(await u.summary.check(facts(afterWaking))).toEqual({ started: null, reason: "A summary is already being written." });
    await u.summary.result(pending.id, shortNight);
    expect(u.store.read().days[today]![0]!.basis).toEqual({ recovery: 72, asleepMinutes: 185 });
    u.at("2026-11-30T23:05:00.000Z");
    expect((await u.summary.check(facts(afterWaking))).started).toBe("morning");
    expect(u.summary.day(today)).toEqual([]);
    u.done();
  });

  it("never takes words down while the night cannot be read, and never judges a version kept without its numbers", async () => {
    const t = setup();
    await t.summary.check(facts());
    await t.summary.result(t.store.read().pending!.id, shortNight);
    const kept = fs.readFileSync(t.store.file, "utf8");
    t.at("2026-12-01T05:36:09.000Z");
    expect((await t.summary.check(facts({ recovery: null, sleep: { asleep: null, score: null } }))).started).toBeNull();
    expect((await t.summary.check(facts({ recovery: null, sleep: afterWaking.sleep }))).started).toBeNull();
    expect(fs.readFileSync(t.store.file, "utf8")).toBe(kept);
    t.done();

    // A file from before `basis` existed: no basis. It loads, it is shown, and it is left as it is.
    const u = setup("2026-12-01T05:36:09.000Z");
    const old = { days: { [today]: [{ at: "2026-11-30T23:00:20.000Z", kind: "morning", title: shortNight.title, text: shortNight.text, ms: 6_000, workouts: 0 }] }, starts: { [today]: 1 }, pending: null };
    fs.writeFileSync(u.store.file, JSON.stringify(old), { mode: 0o600 });
    expect(await u.summary.check(facts(afterWaking))).toEqual({ started: null, reason: "Nothing new since the last summary." });
    expect(u.summary.day(today).map((v) => v.title)).toEqual([shortNight.title]);
    expect(fs.readFileSync(u.store.file, "utf8")).toBe(JSON.stringify(old));
    u.done();
  });
});

// MARK: - The whole service: no answer carries words from a night that has since changed

const span = 60;
const dayKey = (offset: number) => new Date(Date.parse(today + "T00:00:00Z") - offset * 86_400_000).toISOString().slice(0, 10);
/** Made-up ring nights with every recovery input, ending the day before; today's night is given by the test. */
const earlier = Array.from({ length: span - 1 }, (_, i) => ({
  day: dayKey(span - 1 - i), sleep: 70 + (i % 9), readiness: 68 + (i % 11), activity: 75, steps: 8000 + i * 13,
  sleepSeconds: 20_000 + (i % 7) * 600, hrv: 20 + (i % 9), restingHeartRate: 58 + (i % 5), stressSeconds: 3600,
  night: { averageHeartRate: 64 + (i % 6), temperatureDeviation: ((i % 5) - 2) / 10, breathing: 15 + (i % 3) / 2 },
}));
/**
 * Today's night twice (made up). First as the ring has it at midnight: 3h 5m and 31 ms. Then as Oura gives it
 * at 06:36: 7h 19m asleep, in bed 20:02 to 04:41, sleep score 64.
 */
const partNight = { day: today, sleep: null as number | null, readiness: null as number | null, activity: null, steps: 0, sleepSeconds: 11_100, hrv: 31, restingHeartRate: 60, stressSeconds: 0,
  night: { bedStart: "2026-11-30T20:02:17.000+01:00", bedEnd: "2026-11-30T23:21:47.000+01:00", averageHeartRate: 66, temperatureDeviation: 0.04, breathing: 15.25 } };
const wholeNight: typeof partNight = { ...partNight, sleep: 64, readiness: 70, sleepSeconds: 26_340, night: { ...partNight.night, bedEnd: "2026-12-01T04:41:47.000+01:00" } };

let made: ReturnType<typeof makeService> | null = null;
afterEach(() => { vi.useRealTimers(); made?.service.stopTimers(); made?.cleanup(); made = null; });
/** Lets the check that /health/now starts after its answer finish (only Date is faked, so this is a real wait). */
const settle = () => new Promise((resolve) => setTimeout(resolve, 50));

describe("a summary follows the night: the phone and the card", () => {
  // The first write waits for the night to arrive, so a midnight summary is never written. The rest of this
  // test (the words left out of the first answer after the night moves, then written again) uses a night that
  // moves after the user is up.
  it("writes nothing from the part night at midnight, then leaves outdated words out of the first answer after the night moves, and shows the new ones", async () => {
    // 01:30 in Berlin, the zone `npm test` sets, and 00:30 in UTC: 1 December in both. ("Today" follows TZ, so a zone
    // west of UTC would still be on 30 November here.)
    vi.useFakeTimers({ toFake: ["Date"], now: Date.parse("2026-12-01T00:30:00.000Z") });
    let night = partNight;
    const oura: OuraSource = async () => ({ status: "ready", checkedAt: new Date().toISOString(), message: null, days: [...earlier, night] });
    const m = makeService({ oura });
    made = m;
    const answers: RunResult[] = [];
    const runner = fakeRunner(answers);
    const work = () => runOnce({ app: "http://lan.test", token: tokens.worker, runner, promptsRoot: "/app/prompts", fetch: m.lanFetch });
    const now = async () => (await (await m.phone("/health/now")).json()) as { stats: Array<{ key: string; text: string }>; summary?: Array<{ h: string }> };
    const card = async () => (await (await m.lan("/reader/card", { headers: m.auth(tokens.reader) })).json()) as { summaries: Record<string, Array<{ h: string }>> };
    const days = async () => ((await (await m.phone("/health/days?days=7")).json()) as { days: Array<{ d: string; sm?: Array<{ h: string }> }> }).days.find((row) => row.d === today)!;

    // A score exists for the new day from the part of the night the ring has synced, but no steps on the new day
    // and no Watch night: the night has not arrived, so nothing is written and none of the day's three is used.
    expect(nightBasis(await oura("Europe/Berlin"), null, today).recovery).not.toBeNull();
    await m.service.checkSummaryNow();
    expect(m.service.parts.summaryStore.read().pending).toBeNull();
    expect(m.service.parts.summaryStore.read().starts[today]).toBeUndefined();
    // Night-time syncs of more of the night, still in bed: still nothing.
    night = { ...partNight, sleepSeconds: 18_000, steps: 40 };
    await m.service.checkSummaryNow();
    night = { ...partNight, sleepSeconds: 21_600, steps: 90 };
    await m.service.checkSummaryNow();
    expect(m.service.parts.summaryStore.read().starts[today]).toBeUndefined();

    // 06:36: the user is up and the ring has synced the whole night: the morning summary is written once.
    vi.setSystemTime(Date.parse("2026-12-01T05:36:00.000Z"));
    night = { ...wholeNight, steps: 250 };
    await m.service.checkSummaryNow();
    const first = nightBasis(await oura("Europe/Berlin"), null, today);
    expect(first.asleepMinutes).toBe(439);
    expect(m.service.parts.summaryStore.read().pending!.basis).toEqual(first);
    answers.push(cannedAnswer({ title: "A long night", text: "Sleep was 7h 19m last night, more than your usual. A solid session fits today, and an early night keeps it going." }));
    expect(await work()).toBe("done");
    expect(runner.calls[0]!.stdin).toContain("7h 19m");
    expect((await card()).summaries[today]?.map((v) => v.h)).toEqual(["A long night"]);
    expect((await days()).sm?.map((v) => v.h)).toEqual(["A long night"]);
    expect((await now()).summary?.map((v) => v.h)).toEqual(["A long night"]);
    await settle();
    expect(m.service.parts.summaryStore.read().pending).toBeNull();

    // 07:30: Oura gives the night again with 15 more minutes asleep. No check has run since: the card and
    // health/days start none, so the store still shows the old words as they answer.
    vi.setSystemTime(Date.parse("2026-12-01T06:30:00.000Z"));
    night = { ...wholeNight, steps: 900, sleepSeconds: 27_240 };
    expect((await card()).summaries[today]).toBeUndefined();
    expect((await days()).sm).toBeUndefined();
    expect(m.service.parts.summary.day(today).map((v) => v.title)).toEqual(["A long night"]);
    const later = await now();
    expect(later.stats.find((s) => s.key === "sleep")!.text).toBe("7h 34m");
    expect(later.summary).toBeUndefined();

    // The check health/now starts takes the old words down in the store and starts the new summary.
    await vi.waitFor(() => expect(m.service.parts.summaryStore.read().pending).not.toBeNull());
    const store = m.service.parts.summaryStore.read();
    expect(store.days[today]![0]).toMatchObject({ title: "A long night", basis: first, withdrawn: "2026-12-01T06:30:00.000Z" });
    expect(store.starts[today]).toBe(2);
    const moved = nightBasis(await oura("Europe/Berlin"), null, today);
    expect(moved.asleepMinutes).toBe(454);
    expect(store.pending).toMatchObject({ kind: "morning", basis: moved });
    answers.push(cannedAnswer({ title: "A longer night", text: "Sleep was 7h 34m last night, more than your usual. A solid session fits today, and an early night keeps it going." }));
    expect(await work()).toBe("done");
    expect(runner.calls[1]!.stdin).toContain("7h 34m");
    expect((await card()).summaries[today]?.map((v) => v.h)).toEqual(["A longer night"]);
    expect((await now()).summary?.map((v) => v.h)).toEqual(["A longer night"]);
    await settle();
    expect(m.service.parts.summaryStore.read().starts[today]).toBe(2);
  });

  it("gives the same two numbers from the snapshots as from the facts", () => {
    for (const night of [partNight, wholeNight]) {
      const oura = { status: "ready" as const, checkedAt: null, message: null, days: [...earlier, night] };
      expect(nightBasis(oura, null, today)).toEqual(summaryBasis(summaryFacts(oura, null, null, today)));
    }
    // With no ring night the Watch's time asleep stands in, in both.
    // navfit-both: the Watch's whole night (watchAsleepSeconds), never the split watchSleepSeconds.
    const split = { day: today, watchSteps: 70, watchSleepSeconds: 14_100, watchHrv: 39, watchRestingHeartRate: null, vo2Max: null, heartRateRecovery: null, weightKg: null, bodyFatPercent: null, leanMassKg: null, workoutMinutes: null, workoutCount: null };
    expect(nightBasis({ status: "ready", checkedAt: null, message: null, days: earlier }, { importedAt: "2026-12-01T06:10:00.000Z", days: [split] } as never, today).asleepMinutes).toBeNull();
    const watch = { importedAt: "2026-12-01T06:10:00.000Z", days: [{ ...split, watchNightStart: "2026-11-30T22:50:00+01:00", watchNightEnd: "2026-12-01T06:20:00+01:00", watchAsleepSeconds: 14_100 }] };
    const noRing = { status: "ready" as const, checkedAt: null, message: null, days: earlier };
    expect(nightBasis(noRing, watch as never, today)).toEqual(summaryBasis(summaryFacts(noRing, watch as never, null, today)));
    expect(nightBasis(noRing, watch as never, today).asleepMinutes).toBe(235);
  });
});
