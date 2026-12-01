// NavFit's day summary rules: the day's facts,
// when a summary is due, the checker for an answer, and the feed helpers. Pure: no files, no network.
// The chat prompt is not here: the worker has its own (prompts/summary.md in the service).
import type { z } from "zod";
import { localDateKey, type AppleHealthSnapshot } from "./health-data";
import type { ouraSnapshotSchema } from "./oura";
import type { foodNow } from "./food";
import { bandWords, createRecovery, recoveryNights, weekCount } from "./recovery";
import { shiftDay, workoutMinutesByDay } from "./health-view";
import { createScores, shownRecovery, sleepReasons, watchAsleep, type StrengthSession } from "./scores";

type Oura = z.infer<typeof ouraSnapshotSchema>;

export type SummaryKind = "morning" | "workout";
/**
 * Last night's two headline numbers as a summary was written from them: Recovery as the user sees it, and the
 * time asleep in minutes. Kept with each version, so a night that changes afterwards can be seen: a ring can
 * sync part of a night by midnight, and words written from it would still stand beside the whole night in
 * the morning. Null where the facts had none.
 */
export type SummaryBasis = { recovery: number | null; asleepMinutes: number | null };
/** One summary as written: when, why, the title and the lines, how long the chat took, and the workouts it knew of. */
export type SummaryVersion = {
  at: string; kind: SummaryKind; title: string; text: string; ms: number; workouts: number;
  /** When it was withdrawn (kept on disk, never shown, never counted as the day's summary). */
  withdrawn?: string;
  /** Last night's numbers it was written from. Left out on versions written before this field existed: those are never judged. */
  basis?: SummaryBasis;
};
/** The versions still shown: every one not withdrawn. */
export const shown = (versions: readonly SummaryVersion[] | undefined) => (versions ?? []).filter((v) => !v.withdrawn);
export type Pending = { id: string; day: string; kind: SummaryKind; threadId: string | null; startedAt: number; workouts: number; numbers: string[]; basis?: SummaryBasis; required?: string[] };
export type SummaryLog = { days: Record<string, SummaryVersion[]>; starts: Record<string, number>; pending: Pending | null };

/** At most this many chats a day, counted when they start (a failed one counts too). */
export const summaryLimit = 3;
/** A chat that has not answered after this long is given up and removed. */
export const summaryTimeoutMs = 5 * 60_000;
/** How long the hidden chat stays after its answer, before it is deleted. */
export const summaryKeepDays = 400;
export const emptySummaryLog = (): SummaryLog => ({ days: {}, starts: {}, pending: null });

// MARK: - The day's numbers

const whole = new Intl.NumberFormat("en-GB", { maximumFractionDigits: 0 });
const duration = (seconds: number) => {
  const minutes = Math.round(seconds / 60);
  return `${Math.floor(minutes / 60)}h ${minutes % 60}m`;
};

/** Only what the chat is given: the day's numbers, already written the way the app writes them. */
export type SummaryFacts = {
  day: string;
  recovery: { value: number; band: string; coverage: string } | null;
  parts: Array<{ signal: string; lastNight: string; usual: string; effect: string }>;
  /** The last 7 nights as a count of the nightly bands, and the factual lines. No weekly score. */
  week: { count: string | null; lines: string[] };
  /**
   * asleep: the ring's time asleep, else the Watch's whole night (never the split watchSleepSeconds). score and
   * band: NavFit's Sleep s1, as the Sleep ring shows it. reasons: when the band is Fair or lower, its main
   * reasons in a few plain words ("66 minutes awake after falling asleep"), for the words to name.
   */
  sleep: { asleep: string | null; score: number | null; band?: string; reasons?: string[] };
  /** NavFit's Strain so far today, as the Strain ring shows it (t2; v1 on a day without Watch heart rate). */
  strainSoFar: number | null;
  steps: string | null;
  workouts: { count: number; minutes: number };
  /**
   * Today's food against the user's own goals: eaten, goal and what is left (or how far over) for kcal and each
   * macro, each goal null when the user has none. Present when anything is eaten or any goal is set.
   */
  food: {
    eatenKcal: number; kcalGoal: number | null; kcalLeft: number | null; kcalOver: number | null; burnedKcal: number | null;
    proteinG: number; proteinGoalG: number | null; proteinLeftG: number | null;
    carbsG: number; carbsGoalG: number | null; carbsLeftG: number | null;
    fatG: number; fatGoalG: number | null; fatLeftG: number | null;
  } | null;
  morning: { rating: string; lastNight: string[] } | null;
  /** Today's finished NavFit sessions, one plain line each (name, sets, total weight, effort). Left out when there are none. */
  workoutsLoggedToday?: string[];
  /**
   * Whether last night's data has arrived (`nightArrived`): the first summary of a day waits for it. Left out
   * (facts made by hand, or by an older caller) counts as arrived. Never shown to the chat.
   */
  nightArrived?: boolean;
};

/** What NavFit's own workout log adds to the day (server-workouts.ts): minutes by day for Strain, and today's finished sessions as lines. */
export type NavfitDay = { minutes: ReadonlyMap<string, number>; sessions: string[]; strength?: ReadonlyMap<string, ReadonlyArray<StrengthSession>> };

const tagWords: Record<string, string> = { alcohol: "alcohol", lateMeal: "late meal", ill: "ill", travel: "travel" };

/**
 * The day's own numbers as the rings show them (upload contract v1): NavFit's shown Recovery
 * for last night, NavFit's Sleep s1 and Strain t2. Steps follow /health/now's rule (the Watch first; on the
 * day of the last upload the higher count).
 */
function dayNumbers(oura: Oura | null, apple: AppleHealthSnapshot, today: string, navfit: NavfitDay | null) {
  const ringDays = oura?.days ?? [];
  const appleDays = apple?.days ?? [];
  const ring = new Map(ringDays.map((row) => [row.day, row]));
  const watch = new Map(appleDays.map((row) => [row.day, row]));
  const partDay = apple ? localDateKey(Date.parse(apple.importedAt)) : null;
  const stepsOn = (day: string) => {
    const a = watch.get(day)?.watchSteps ?? null;
    const o = ring.get(day)?.steps ?? null;
    if (day === partDay && a !== null && o !== null) return Math.max(a, o);
    return a ?? o;
  };
  const calc = createRecovery(recoveryNights(ringDays, appleDays), workoutMinutesByDay(appleDays, navfit?.minutes));
  const scores = createScores({ oura: ringDays, apple: appleDays, steps: stepsOn, navfitMinutes: navfit?.minutes, strength: navfit?.strength, v2: (day) => calc.lastNight(day) });
  const nightOf = (day: string) => (shownRecovery === "v3" ? scores.recoveryV3(day) : calc.lastNight(day));
  const night = nightOf(today);
  const sleepSeconds = ring.get(today)?.sleepSeconds ?? watchAsleep(watch.get(today)) ?? null;
  return { calc, scores, night, nightOf, sleepSeconds, steps: stepsOn(today), arrived: nightArrived(scores, today, stepsOn(today)) };
}

/** The bands a Sleep score must be named in, with its main reasons (so the words never say "strong, rested" beside a Fair Sleep). */
export const lowSleepBands = ["Fair", "Low", "Very low"];
function sleepFacts(sleepSeconds: number | null, s1: ReturnType<ReturnType<typeof createScores>["sleep"]>): SummaryFacts["sleep"] {
  const out: SummaryFacts["sleep"] = { asleep: sleepSeconds === null ? null : duration(sleepSeconds), score: s1?.value ?? null };
  if (!s1) return out;
  out.band = s1.band;
  if (lowSleepBands.includes(s1.band)) out.reasons = sleepReasons(s1);
  return out;
}
/** The numbers the words must name: the Sleep score when Sleep is Fair or lower. */
export function requiredNumbers(facts: SummaryFacts): string[] {
  return facts.sleep.score !== null && facts.sleep.band && lowSleepBands.includes(facts.sleep.band) ? [String(facts.sleep.score)] : [];
}

/** Steps on the day that show the user is up: a trip to the bathroom in the night stays under it. */
export const upSteps = 200;
/**
 * Whether last night's data has arrived, from the data only, never from the clock: the Watch's whole night
 * that ended on the day is there (the phone sends it only once the night's pieces are written), or the ring's
 * night is there and the user has walked at least 200 steps on the day. Just after midnight the ring can hold part
 * of the night (Oura files an evening bedtime under the next day) and no steps for the new day, so nothing is
 * written until the user is up.
 */
export function nightArrived(scores: ReturnType<typeof createScores>, day: string, steps: number | null): boolean {
  const pair = scores.pairs.get(day);
  if (!pair) return false;
  // Only a Watch night that ended on this day: an evening part night the phone filed under the day before
  // (matched to the ring's night by overlap) says nothing about whether the night is over.
  if (pair.watch?.day === day) return true;
  return !!pair.ring && pair.ring.asleep !== null && (steps ?? 0) >= upSteps;
}

export function summaryFacts(oura: Oura | null, apple: AppleHealthSnapshot, food: ReturnType<typeof foodNow> | null, today: string, navfit: NavfitDay | null = null): SummaryFacts {
  const watch = (apple?.days ?? []).find((row) => row.day === today);
  const { calc, scores, night, nightOf, sleepSeconds, steps, arrived } = dayNumbers(oura, apple, today, navfit);
  const trend = calc.trend(today);
  const workoutMinutes = watch?.workoutMinutes ?? 0;
  const rating = watch?.feel;
  return {
    day: today,
    recovery: night?.display != null && night.band ? { value: night.display, band: bandWords[night.band], coverage: night.coverage } : null,
    parts: (night?.parts ?? []).map((part) => ({ signal: part.title, lastNight: part.rawText, usual: part.usualText, effect: part.phrase })),
    week: { count: weekCount(Array.from({ length: 7 }, (_, i) => nightOf(shiftDay(today, -i))?.display)), lines: trend.lines },
    sleep: sleepFacts(sleepSeconds, scores.sleep(today)),
    strainSoFar: scores.strain(today)?.value ?? null,
    steps: steps === null ? null : whole.format(steps),
    workouts: { count: watch?.workoutCount ?? 0, minutes: Math.round(workoutMinutes) },
    food: foodFacts(food),
    morning: typeof rating === "number" ? { rating: `${rating} of 5, where 3 is a usual morning`, lastNight: (watch?.tags ?? []).map((tag) => tagWords[tag] ?? tag) } : null,
    ...(navfit?.sessions.length ? { workoutsLoggedToday: navfit.sessions } : {}),
    nightArrived: arrived,
  };
}

/** What is left of a goal, never below 0 (going over is said once, for kcal). */
const leftOver = (left: number | null | undefined) => (left === null || left === undefined ? null : Math.max(0, left));

/** Today's food for the facts: eaten against the goals, what is left, and how far over the kcal goal. Null with nothing eaten and no goal. */
export function foodFacts(food: ReturnType<typeof foodNow> | null): SummaryFacts["food"] {
  if (!food) return null;
  const goals = food.goals ?? { kcal: null, protein: food.proteinGoal ?? null, carbs: null, fat: null };
  const kcalGoal = food.kcalGoal ?? null;
  const anyGoal = kcalGoal !== null || goals.protein !== null || goals.carbs !== null || goals.fat !== null;
  if (food.eaten === null && !anyGoal) return null;
  const left = food.left;
  return {
    eatenKcal: Math.round(food.eaten ?? 0), kcalGoal, kcalLeft: leftOver(left?.kcal), kcalOver: left?.kcal != null && left.kcal < 0 ? -left.kcal : null, burnedKcal: food.burned,
    proteinG: Math.round(food.protein ?? 0), proteinGoalG: goals.protein, proteinLeftG: leftOver(left?.protein),
    carbsG: Math.round(food.carbs ?? 0), carbsGoalG: goals.carbs, carbsLeftG: leftOver(left?.carbs),
    fatG: Math.round(food.fat ?? 0), fatGoalG: goals.fat, fatLeftG: leftOver(left?.fat),
  };
}

/** Every number in the facts, as written, so the answer can be checked for real ones. */
export function factNumbers(facts: SummaryFacts): string[] {
  return [...new Set((JSON.stringify({ ...facts, day: undefined }).match(/\d+(?:[.,]\d+)*/g) ?? []).map((n) => n.replace(/,/g, "")))];
}

// MARK: - A summary follows the night it describes

/** "7h 11m", as `duration` writes it, in minutes. Null for anything else. */
const minutesOf = (text: string | null) => {
  const found = /^(\d+)h (\d+)m$/.exec(text ?? "");
  return found ? Number(found[1]) * 60 + Number(found[2]) : null;
};

/** Last night's two headline numbers in the facts. */
export function summaryBasis(facts: SummaryFacts): SummaryBasis {
  return { recovery: facts.recovery?.value ?? null, asleepMinutes: minutesOf(facts.sleep.asleep) };
}

/** The same two numbers straight from the snapshots, for an answer that has no facts in hand. Equal to `summaryBasis(summaryFacts(...))`. */
export function nightBasis(oura: Oura | null, apple: AppleHealthSnapshot, day: string): SummaryBasis {
  // The shown Recovery for the night and the ring's time asleep, else the Watch's whole night: as the facts take them.
  const { night, sleepSeconds } = dayNumbers(oura, apple, day, null);
  return { recovery: night?.display != null && night.band ? night.display : null, asleepMinutes: sleepSeconds === null ? null : Math.round(sleepSeconds / 60) };
}

/** How far last night's numbers may move before a summary written from them no longer matches what the app shows. */
export const basisTolerance = { recovery: 3, asleepMinutes: 10 } as const;

/**
 * True when a number both have has moved by its tolerance or more. A missing number is never a move, and
 * a version without a basis is never judged: only what is known to be wrong is taken down.
 */
export function basisMoved(written: SummaryBasis | undefined, now: SummaryBasis): boolean {
  if (!written) return false;
  const moved = (a: number | null, b: number | null, by: number) => typeof a === "number" && typeof b === "number" && Math.abs(a - b) >= by;
  return moved(written.recovery, now.recovery, basisTolerance.recovery) || moved(written.asleepMinutes, now.asleepMinutes, basisTolerance.asleepMinutes);
}

/** A day's shown versions that still match last night's numbers as they are now. */
export const matching = (versions: readonly SummaryVersion[] | undefined, now: SummaryBasis) => shown(versions).filter((v) => !basisMoved(v.basis, now));

/**
 * The shown versions of the facts' day written from numbers last night no longer has. None while there
 * is no score now: a night that cannot be read never takes a summary down.
 */
export function outdated(log: SummaryLog, facts: SummaryFacts): SummaryVersion[] {
  if (!facts.recovery) return [];
  const now = summaryBasis(facts);
  return shown(log.days[facts.day]).filter((v) => basisMoved(v.basis, now));
}

/**
 * What is due now: the morning summary once last night's score exists, a new one after a new workout, the
 * day's summary again (of the same kind) when last night's numbers have moved on since it was written, or nothing.
 */
export function summaryDue(log: SummaryLog, facts: SummaryFacts, now: number): SummaryKind | null {
  if (!facts.recovery) return null;
  if ((log.starts[facts.day] ?? 0) >= summaryLimit) return null;
  if (log.pending && now - log.pending.startedAt < summaryTimeoutMs) return null;
  const versions = shown(log.days[facts.day]);
  // The first summary of the day waits for last night's data to arrive (never for a clock time).
  if (!versions.length) return facts.nightArrived === false ? null : "morning";
  const current = matching(versions, summaryBasis(facts));
  if (!current.length) return versions.at(-1)!.kind;
  return facts.workouts.count > current.at(-1)!.workouts ? "workout" : null;
}

const emoji = /\p{Extended_Pictographic}/u;
const medical = /\b(diagnos\w*|disease|medical|doctor|prescri\w*|symptom\w*|medication)\b/i;

/** Checks the chat's answer. Returns the cleaned title and text, or the reason it was refused, so the chat can fix it. */
export function checkSummary(json: unknown, numbers: readonly string[],
  /** Numbers the text must name (requiredNumbers: the Sleep score when Sleep is Fair or lower). */
  required: readonly string[] = []): { title: string; text: string } | { problem: string } {
  if (!json || typeof json !== "object") return { problem: "The file must hold one JSON object with title and text." };
  const raw = json as { title?: unknown; text?: unknown };
  if (typeof raw.title !== "string" || typeof raw.text !== "string") return { problem: "title and text must both be strings." };
  const title = raw.title.replace(/\s+/g, " ").trim().replace(/[.:]+$/, "");
  const text = raw.text.replace(/\s+/g, " ").trim();
  if (title.length < 3 || title.length > 48) return { problem: "The title must be 3 to 48 characters." };
  if (text.length < 40 || text.length > 420) return { problem: "The text must be 40 to 420 characters." };
  const words = text.split(" ").length;
  if (words > 60) return { problem: `The text has ${words} words; keep it to 60 or fewer.` };
  if (emoji.test(title) || emoji.test(text)) return { problem: "No emojis." };
  if (/[!#]/.test(title + text)) return { problem: "No exclamation marks or hashtags." };
  if (medical.test(title + " " + text)) return { problem: "No medical claims: describe the user's own numbers only." };
  if (/\btrend\b\D{0,30}\d/i.test(title + " " + text)) return { problem: "Never state a weekly score: describe the week by its count of nights instead." };
  const real = new Set(numbers);
  const named = new Set((text.match(/\d+(?:[.,]\d+)*/g) ?? []).map((n) => n.replace(/,/g, "")).filter((n) => real.has(n)));
  if (named.size < 2) return { problem: "Name at least two of the real numbers you were given, written as given." };
  const said = new Set((text.match(/\d+(?:[.,]\d+)*/g) ?? []).map((n) => n.replace(/,/g, "")));
  const missing = required.filter((n) => !said.has(n));
  if (missing.length) return { problem: `Sleep is low today: name the Sleep score ${missing.join(" and ")} with its band, and its main reason in a few plain words.` };
  return { title, text };
}

/** A version as the feeds send it: h the title, x the text, a when, k "w" after a workout (left out for the morning). */
export type SummaryOut = { h: string; x: string; a: string; k?: "w" };
export const summaryOut = (version: SummaryVersion): SummaryOut =>
  ({ h: version.title, x: version.text, a: version.at, ...(version.kind === "workout" ? { k: "w" as const } : {}) });

/** The last week for health/days: the latest version of each day, and today's earlier ones too. */
export function summariesForFeed(days: Record<string, SummaryVersion[]>, today: string): Record<string, SummaryOut[]> {
  const out: Record<string, SummaryOut[]> = {};
  for (let i = 0; i < 7; i++) {
    const key = shiftDay(today, -i);
    const versions = shown(days[key]);
    if (!versions.length) continue;
    out[key] = (i === 0 ? versions : versions.slice(-1)).map(summaryOut);
  }
  return out;
}
