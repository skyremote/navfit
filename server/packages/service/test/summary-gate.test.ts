// The gate that stops a day's first summary being written from half a night. Oura files an evening bedtime under
// the next day, so at midnight the ring can already have a row for the new day from the part of the night it has
// synced, Recovery has a number, and the summary check (every five minutes) would find the morning summary due. Now the first summary of a day waits until the
// night has arrived, judged from the data only: the Watch's whole night for the day, or the ring's night with
// The user up and about (200 steps on the day). The facts carry the numbers the rings show: Sleep s1, the shown
// Recovery, Strain t2. Made-up data only.
import fs from "node:fs";
import path from "node:path";
import { describe, expect, it, vi } from "vitest";
import { createScores, type StrengthSession } from "@navaigate/navfit-core/scores";
import { checkSummary, factNumbers, nightArrived, nightBasis, requiredNumbers, summaryBasis, summaryDue, summaryFacts, upSteps, type SummaryLog } from "@navaigate/navfit-core/summary";
import { healthNow } from "@navaigate/navfit-core/health-now";
import type { OuraSource } from "../src/service";
import { cannedAnswer, fakeRunner, runOnce, type RunResult } from "../src/worker";
import { makeService, tokens } from "./helpers";

const card = JSON.parse(fs.readFileSync(path.join(__dirname, "ported", "tests", "fixtures", "navfit-both", "card.json"), "utf8"));
const today = card.today as string;
const empty: SummaryLog = { days: {}, starts: {}, pending: null };
const at = Date.parse("2026-11-30T23:00:20.000Z");
type Row = Record<string, unknown> & { day: string };
const withToday = (ring: Row | null, watch: Row | null) => ({
  oura: { ...card.oura, days: [...card.oura.days.filter((r: Row) => r.day !== today), ...(ring ? [ring] : [])] },
  apple: { ...card.apple, importedAt: "2026-11-30T23:00:00.000Z", days: [...card.apple.days.filter((r: Row) => r.day !== today), ...(watch ? [watch] : [])] },
});
const ringToday = card.oura.days.find((r: Row) => r.day === today) as Row & { night: Record<string, unknown> };
/** The ring's 1 December row as it stands at midnight: 3h 5m from 20:02 to 23:21, no steps on the new day. */
const partRing = { ...ringToday, sleep: null, readiness: null, steps: null, sleepSeconds: 11_100, night: { ...ringToday.night, bedEnd: "2026-11-30T23:21:00+01:00", inBedSeconds: 11_940 } };

describe("the first summary of a day waits for the night", () => {
  it("1 December at 00:00:20: a part night on the ring, no Watch night, no steps: nothing is due", () => {
    const { oura, apple } = withToday(partRing, null);
    const facts = summaryFacts(oura, apple, null, today);
    expect(facts.recovery).not.toBeNull(); // the old rule's only condition, which let it through
    expect(facts.nightArrived).toBe(false);
    expect(summaryDue(empty, facts, at)).toBeNull();
  });

  it("the ring's night counts once the user is up (200 steps on the day); the Watch's whole night counts at once", () => {
    const ring = { ...ringToday, steps: upSteps };
    const up = withToday(ring, null);
    expect(summaryFacts(up.oura, up.apple, null, today).nightArrived).toBe(true);
    const still = withToday({ ...ringToday, steps: upSteps - 1 }, null);
    expect(summaryFacts(still.oura, still.apple, null, today).nightArrived).toBe(false);
    const watchRow = card.apple.days.find((r: Row) => r.day === today) as Row;
    const watched = withToday({ ...ringToday, steps: 0 }, { ...watchRow, watchSteps: 0 });
    const facts = summaryFacts(watched.oura, watched.apple, null, today);
    expect(facts.nightArrived).toBe(true);
    expect(summaryDue(empty, facts, at)).toBe("morning");
    // nightArrived reads the same pairs the scores use.
    const scores = createScores({ oura: watched.oura.days, apple: watched.apple.days, steps: () => 0 });
    expect(nightArrived(scores, today, 0)).toBe(true);
  });

  it("facts made by hand, or by an older caller, without nightArrived count as arrived", () => {
    const facts = summaryFacts(card.oura, card.apple, null, today);
    const { nightArrived: _gone, ...older } = facts;
    expect(summaryDue(empty, older, at)).toBe("morning");
  });
});

describe("the facts carry the numbers the rings show", () => {
  it("Sleep s1, the shown Recovery and Strain t2, the same as /health/now, and the basis matches nightBasis", () => {
    const strength = new Map(Object.entries(card.workouts.strength)) as Map<string, StrengthSession[]>;
    const navfit = { minutes: new Map<string, number>(), sessions: [], strength };
    const facts = summaryFacts(card.oura, card.apple, null, today, navfit);
    const now = healthNow(card.oura, card.apple, today, at, new Map(), strength);
    expect(facts.sleep.score).toBe(now.scores.sleep);
    expect(facts.recovery!.value).toBe(now.scores.recovery);
    expect(facts.strainSoFar).toBe(now.scores.strain);
    expect(nightBasis(card.oura, card.apple, today)).toEqual(summaryBasis(facts));
  });
});

describe("a part night and a low Sleep score", () => {
  it("a Watch part night filed under the day before does not count as the night having arrived", () => {
    // Midnight on 1 Dec: the ring's part night 20:02 to 23:21 (filed under 1 Dec) and the Watch's evening night of
    // the same hours (filed under 30 Nov, the day it ended), no steps on the new day.
    const prev = card.apple.days.find((r: Row) => r.day === "2026-11-30") as Row;
    const evening = { ...prev, watchNightStart: "2026-11-30T20:03:00+01:00", watchNightEnd: "2026-11-30T23:20:00+01:00", watchAsleepSeconds: 10_980 };
    const { oura, apple } = withToday(partRing, null);
    const days = apple.days.map((r: Row) => (r.day === "2026-11-30" ? evening : r));
    const facts = summaryFacts(oura, { ...apple, days }, null, today);
    expect(facts.recovery).not.toBeNull();
    expect(facts.nightArrived).toBe(false);
    expect(summaryDue(empty, facts, at)).toBeNull();
  });

  it("1 Dec's facts name Sleep with its band and main reasons, and the words must name the score", () => {
    // A made-up early night on 1 December from the ring (20:02 to 04:41, 7h 19m asleep, 80.5 min awake with 16.5 to fall asleep).
    const night = { ...ringToday, steps: 491, sleepSeconds: 26_340, night: { ...ringToday.night, bedStart: "2026-11-30T20:02:17.000+01:00", bedEnd: "2026-12-01T04:41:47.000+01:00",
      inBedSeconds: 31_170, latencySeconds: 990, deepSeconds: 3_900, remSeconds: 5_200, lightSeconds: 17_240, awakeSeconds: 4_830 } };
    const { oura, apple } = withToday(night, null);
    const facts = summaryFacts(oura, apple, null, today);
    expect(facts.sleep.asleep).toBe("7h 19m");
    expect(["Fair", "Low", "Very low"]).toContain(facts.sleep.band);
    expect(facts.sleep.reasons).toContain("64 minutes awake after falling asleep");
    expect(facts.sleep.reasons!.some((r) => r.startsWith("bedtime 20:02, usual "))).toBe(true);
    const score = String(facts.sleep.score);
    expect(requiredNumbers(facts)).toEqual([score]);
    const numbers = factNumbers(facts);
    // Words that call it strong and rested and never name Sleep are refused with the reason.
    const morning = { title: "A strong, rested morning", text: "Recovery is 88 after 7h 19m of sleep, well above your usual 6h 40m. Strain is only 4 so far. A harder session fits today." };
    expect(checkSummary(morning, [...numbers, "88", "6h", "40m", "4"], requiredNumbers(facts))).toEqual({ problem: `Sleep is low today: name the Sleep score ${score} with its band, and its main reason in a few plain words.` });
    const named = { title: "A short, broken night", text: `Sleep is ${score}, ${facts.sleep.band}, after a 20:02 bedtime and 64 minutes awake. Recovery is still 88, so a normal session fits, and an earlier, longer night tonight helps.` };
    expect(checkSummary(named, [...numbers, "88"], requiredNumbers(facts))).toMatchObject({ title: "A short, broken night" });
    // A Good night needs nothing named.
    expect(requiredNumbers({ ...facts, sleep: { ...facts.sleep, score: 78, band: "Good" } })).toEqual([]);
  });
});

describe("the words must name a low Sleep score: through the queue and the worker (fake runner)", () => {
  it("refuses an answer that leaves the Sleep score out, sends the reason with the retry, and stores the next", async () => {
    vi.useFakeTimers({ toFake: ["Date"], now: Date.parse("2026-12-01T09:00:00.000Z") });
    const night = { ...ringToday, steps: 491, sleepSeconds: 26_340, night: { ...ringToday.night, bedStart: "2026-11-30T20:02:17.000+01:00", bedEnd: "2026-12-01T04:41:47.000+01:00",
      inBedSeconds: 31_170, latencySeconds: 990, deepSeconds: 3_900, remSeconds: 5_200, lightSeconds: 17_240, awakeSeconds: 4_830 } };
    const days = [...card.oura.days.filter((r: Row) => r.day !== today), night];
    const oura: OuraSource = async () => ({ status: "ready", checkedAt: new Date().toISOString(), message: null, days });
    const m = makeService({ oura });
    try {
      const facts = summaryFacts({ status: "ready", checkedAt: null, message: null, days }, null, null, today);
      const score = String(facts.sleep.score);
      expect(requiredNumbers(facts)).toEqual([score]);
      await m.service.checkSummaryNow();
      expect(m.service.parts.summaryStore.read().pending!.required).toEqual([score]);
      const answers: RunResult[] = [];
      const runner = fakeRunner(answers);
      const work = () => runOnce({ app: "http://lan.test", token: tokens.worker, runner, promptsRoot: "/app/prompts", fetch: m.lanFetch });
      answers.push(cannedAnswer({ title: "A strong, rested morning", text: `Recovery is ${facts.recovery!.value} after 7h 19m of sleep. A harder session fits today, and an early night keeps it going.` }));
      await work();
      expect(m.service.parts.summary.day(today)).toEqual([]);
      answers.push(cannedAnswer({ title: "A short, broken night", text: `Sleep is ${score}, ${facts.sleep.band}, after a 20:02 bedtime and 64 minutes awake. Recovery is ${facts.recovery!.value}, so a normal session fits, and an earlier night helps.` }));
      expect(await work()).toBe("done");
      expect(runner.calls).toHaveLength(2);
      expect(runner.calls[1]!.stdin).toContain(`name the Sleep score ${score}`);
      expect(m.service.parts.summary.day(today).map((v) => v.title)).toEqual(["A short, broken night"]);
    } finally {
      vi.useRealTimers(); m.service.stopTimers(); m.cleanup();
    }
  });
});

describe("one time asleep in the words", () => {
  it("1 Dec with both devices: the facts say the ring's 7h 19m, the reasons use the ring's figures, the score still blends", () => {
    const night = { ...ringToday, steps: 491, sleepSeconds: 26_340, night: { ...ringToday.night, bedStart: "2026-11-30T20:02:17.000+01:00", bedEnd: "2026-12-01T04:41:47.000+01:00",
      inBedSeconds: 31_170, latencySeconds: 990, deepSeconds: 3_900, remSeconds: 5_200, lightSeconds: 17_240, awakeSeconds: 4_830 } };
    const watchRow = card.apple.days.find((r: Row) => r.day === today) as Row;
    const watchNight = { ...watchRow, watchNightStart: "2026-11-30T20:03:40+01:00", watchNightEnd: "2026-12-01T04:39:15+01:00", watchAsleepSeconds: 29_460 };
    const { oura, apple } = withToday(night, watchNight);
    const facts = summaryFacts(oura, apple, null, today);
    expect(facts.sleep.asleep).toBe("7h 19m");
    expect(JSON.stringify(facts)).not.toContain("7h 45m");
    const scores = createScores({ oura: oura.days, apple: apple.days, steps: () => 491 });
    const s = scores.sleep(today)!;
    expect(s.built).toBe("Oura ring and Apple Watch");
    expect(s.asleep).toBe(26_340);
    expect(facts.sleep.score).toBe(s.value);
    for (const reason of facts.sleep.reasons ?? []) expect(reason).not.toMatch(/ ring|Watch/);
    expect(nightBasis(oura, apple, today).asleepMinutes).toBe(439);
  });
});
