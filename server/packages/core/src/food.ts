// NavFit's food rules: the shapes, the goals, the meal and day rules, the totals and the day view.
// Pure: no files, no network. A moment's local day falls back to this process's own zone (TZ).
import { z } from "zod";
import type { AppleHealthSnapshot } from "./health-data";
import { foodRing, kcalFromMacros, kcalGoalOf, type FoodGoals } from "./food-goals";
import { dayKeys } from "./health-view";

export { atGoalHigh, atGoalLow, foodRing, kcalFromMacros, kcalGoalOf, type FoodGoals, type RingState } from "./food-goals";

export const foodPath = "/health/food";
export const foodKeepDays = 400;
export const foodBodyLimit = 3 * 1024 * 1024;
export const foodPhotoLimit = 2 * 1024 * 1024;
/** A meal still being worked out after this long is marked failed. */
export const foodEstimateTimeoutMs = 5 * 60_000;
/** How long the hidden chat stays after its answer, before it is deleted. */
export const foodChatLingerMs = 20_000;

export const meals = ["breakfast", "lunch", "dinner", "snack"] as const;
export type Meal = (typeof meals)[number];

const grams = z.number().finite().min(0).max(5000);
const energy = z.number().finite().min(0).max(10_000);
const macro = z.number().finite().min(0).max(1000);
export const foodItem = z.object({
  name: z.string().trim().min(1).max(120),
  grams,
  kcal: energy,
  protein: macro,
  carbs: macro,
  fat: macro,
}).strict();
export type FoodItem = z.infer<typeof foodItem>;

/** What the estimating chat must write. Anything else is refused. */
export const foodResult = z.object({
  items: z.array(foodItem).min(1).max(40),
  confidence: z.enum(["low", "medium", "high"]),
  note: z.string().trim().min(1).max(300),
  meal: z.enum(meals).optional(),
}).strict();
export type FoodResult = z.infer<typeof foodResult>;

export type Totals = { kcal: number; protein: number; carbs: number; fat: number };
export type FoodEntry = {
  id: string;
  /** The local day it was eaten on, "yyyy-mm-dd". */
  day: string;
  /** When it was eaten, as an ISO time. */
  time: string;
  meal: Meal;
  /** The words the user gave. */
  text: string;
  /** The photo's file name in the photo folder, if the user sent one. */
  photo: string | null;
  state: "working" | "ready" | "failed";
  items: FoodItem[];
  totals: Totals;
  confidence: "low" | "medium" | "high" | null;
  /** One line on what was assumed (portion sizes, cooking fat). */
  note: string | null;
  /** Why it failed, when it did. */
  reason: string | null;
  source: "phone" | "chat";
  createdAt: string;
  /** The hidden chat working it out, while it exists. */
  threadId: string | null;
};
/**
 * The user's own daily goals, each optional. proteinGoal keeps its old name so an older phone still reads
 * and writes it. kcalOffset is from before goals (the ring once filled to burned plus it): kept for the
 * older phone, no longer used for the ring. kcal, carbs and fat are left out of an old file and read as none.
 */
export type FoodSettings = { proteinGoal: number | null; kcalOffset: number; kcalGoal?: number | null; carbsGoal?: number | null; fatGoal?: number | null };
/** One goal change: the goals in force from that day on, until the next change. */
export type GoalChange = FoodGoals & { from: string };
/**
 * goalHistory is left out until the goals first change. Then it starts with the goals before the change
 * (from `goalsSince`, "every day before") and gains one row per day the goals change.
 */
export type FoodLog = { entries: FoodEntry[]; settings: FoodSettings; goalHistory?: GoalChange[] };
/** The first row of the history: the goals that held before any change was dated. */
export const goalsSince = "0000-01-01";

export const emptyLog = (): FoodLog => ({ entries: [], settings: { proteinGoal: null, kcalOffset: 0 } });

// MARK: - Goals

/** A goal of 0 or less, or a missing one, is no goal. */
const goal = (value: number | null | undefined) => (typeof value === "number" && Number.isFinite(value) && value > 0 ? value : null);

export function goalsOf(settings: FoodSettings): FoodGoals {
  return { kcal: goal(settings.kcalGoal), protein: goal(settings.proteinGoal), carbs: goal(settings.carbsGoal), fat: goal(settings.fatGoal) };
}

const sameGoals = (a: FoodGoals, b: FoodGoals) => a.kcal === b.kcal && a.protein === b.protein && a.carbs === b.carbs && a.fat === b.fat;
const onlyGoals = (row: FoodGoals): FoodGoals => ({ kcal: row.kcal, protein: row.protein, carbs: row.carbs, fat: row.fat });

/** The goals in force on a day: the last change on or before it; without any dated change, today's goals. */
export function goalsOn(log: Pick<FoodLog, "settings" | "goalHistory">, day: string): FoodGoals {
  const history = log.goalHistory ?? [];
  if (!history.length) return goalsOf(log.settings);
  let hit: GoalChange | null = null;
  for (const row of history) if (row.from <= day) hit = row;
  return onlyGoals(hit ?? history[0]!);
}

/**
 * The history after the goals became `next` on `today`. A change on the same day replaces that day's
 * row; a row that says the same as the one before it goes; and a history that is back to one row equal
 * to today's goals goes altogether, so setting a goal and putting it back on the same day leaves no trace.
 * Rows before the 400 days the log keeps are dropped, except the one still in force on the first kept day.
 */
export function nextGoalHistory(log: Pick<FoodLog, "settings" | "goalHistory">, next: FoodGoals, today: string): GoalChange[] | undefined {
  const before = goalsOf(log.settings);
  let rows: GoalChange[] = log.goalHistory?.length ? [...log.goalHistory] : [{ from: goalsSince, ...before }];
  rows = rows.filter((row) => row.from < today);
  rows.push({ from: today, ...next });
  const kept: GoalChange[] = [];
  for (const row of rows) if (!kept.length || !sameGoals(kept.at(-1)!, row)) kept.push(row);
  const first = dayKeys(today, foodKeepDays)[0]!;
  const inForce = kept.filter((row) => row.from <= first).at(-1);
  const trimmed = [...(inForce ? [inForce] : []), ...kept.filter((row) => row.from > first)];
  if (trimmed.length === 1 && sameGoals(trimmed[0]!, next)) return undefined;
  return trimmed;
}

/** Settings after a change. A field left out keeps its value, so an older phone sending only proteinGoal and kcalOffset leaves the rest. */
export function mergeSettings(settings: FoodSettings, change: Partial<FoodSettings>): FoodSettings {
  const next: FoodSettings = { ...settings };
  for (const key of ["proteinGoal", "kcalGoal", "carbsGoal", "fatGoal"] as const) if (change[key] !== undefined) next[key] = goal(change[key]);
  if (change.kcalOffset !== undefined) next.kcalOffset = change.kcalOffset;
  return { proteinGoal: next.proteinGoal ?? null, kcalOffset: next.kcalOffset ?? 0, kcalGoal: next.kcalGoal ?? null, carbsGoal: next.carbsGoal ?? null, fatGoal: next.fatGoal ?? null };
}

/** What is left of each goal, from the rounded figures, so eaten plus left adds up on screen. Negative when over; null without a goal. */
export function leftOf(totals: Totals, goals: FoodGoals) {
  const left = (eaten: number, target: number | null) => (target === null ? null : Math.round(target) - Math.round(eaten));
  return { kcal: left(totals.kcal, kcalGoalOf(goals)), protein: left(totals.protein, goals.protein), carbs: left(totals.carbs, goals.carbs), fat: left(totals.fat, goals.fat) };
}

// MARK: - Pure rules

/** This process's own time zone (TZ), or UTC. */
export function defaultZone(): string {
  return Intl.DateTimeFormat().resolvedOptions().timeZone || "UTC";
}

/** The local day and minutes past midnight of a moment: at the phone's own offset when it sent one, otherwise in this server's zone. */
export function localClock(time: Date, offsetMinutes?: number, zone = defaultZone()): { day: string; minutes: number } {
  if (offsetMinutes !== undefined) {
    const shifted = new Date(time.getTime() + offsetMinutes * 60_000);
    return { day: shifted.toISOString().slice(0, 10), minutes: shifted.getUTCHours() * 60 + shifted.getUTCMinutes() };
  }
  const parts = Object.fromEntries(new Intl.DateTimeFormat("en-CA", { timeZone: zone, year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", hourCycle: "h23" })
    .formatToParts(time).map((part) => [part.type, part.value]));
  return { day: `${parts.year}-${parts.month}-${parts.day}`, minutes: Number(parts.hour) * 60 + Number(parts.minute) };
}

/** The offset an ISO time was written with ("+01:00" is 60, "Z" is 0), or undefined. */
export function offsetOf(iso: string): number | undefined {
  if (/z$/i.test(iso)) return 0;
  const match = /([+-])(\d{2}):?(\d{2})$/.exec(iso);
  return match ? (match[1] === "-" ? -1 : 1) * (Number(match[2]) * 60 + Number(match[3])) : undefined;
}

/** The meal a time of day suggests: 04:00 to 10:30 breakfast, 11:30 to 15:00 lunch, 17:00 to 22:00 dinner, otherwise a snack. */
export function mealAt(time: Date, offsetMinutes?: number, zone?: string): Meal {
  const { minutes } = localClock(time, offsetMinutes, zone);
  if (minutes >= 4 * 60 && minutes < 10 * 60 + 30) return "breakfast";
  if (minutes >= 11 * 60 + 30 && minutes < 15 * 60) return "lunch";
  if (minutes >= 17 * 60 && minutes < 22 * 60) return "dinner";
  return "snack";
}

const tenth = (value: number) => Math.round(value * 10) / 10;
export function totalsOf(items: readonly FoodItem[]): Totals {
  const sum = (pick: (item: FoodItem) => number) => tenth(items.reduce((total, item) => total + pick(item), 0));
  return { kcal: Math.round(items.reduce((total, item) => total + item.kcal, 0)), protein: sum((i) => i.protein), carbs: sum((i) => i.carbs), fat: sum((i) => i.fat) };
}

/** Keeps the newest 400 days. */
export function prune(entries: readonly FoodEntry[], today: string): FoodEntry[] {
  const first = dayKeys(today, foodKeepDays)[0]!;
  return entries.filter((entry) => entry.day >= first);
}

/** Saves the estimate on its entry. A late answer for an entry that already failed still counts. */
export function applyResult(entry: FoodEntry, result: FoodResult): FoodEntry {
  return {
    ...entry, state: "ready", items: result.items, totals: totalsOf(result.items), confidence: result.confidence,
    note: result.note, reason: null, meal: result.meal ?? entry.meal,
  };
}

/** Entries still working after five minutes become failed. Returns the log and the chats to remove. */
export function expire(log: FoodLog, now: number): { log: FoodLog; stale: string[] } {
  const stale: string[] = [];
  const entries = log.entries.map((entry) => {
    if (entry.state !== "working" || now - Date.parse(entry.createdAt) < foodEstimateTimeoutMs) return entry;
    if (entry.threadId) stale.push(entry.threadId);
    return { ...entry, state: "failed" as const, reason: "The estimate took longer than five minutes. Try again.", threadId: null };
  });
  return { log: { ...log, entries }, stale };
}

/** Energy burned on a day from Apple Health: active plus resting. Partial when a part is missing or the day is still going. */
export function burnedOn(apple: AppleHealthSnapshot, day: string, today: string) {
  const row = apple?.days.find((d) => d.day === day);
  const active = row?.activeEnergyKcal ?? null;
  const resting = row?.restingEnergyKcal ?? null;
  if (active === null && resting === null) return { burned: null, partial: false, active, resting };
  return { burned: Math.round((active ?? 0) + (resting ?? 0)), partial: day === today || active === null || resting === null, active, resting };
}

export type FoodDay = {
  ok: true;
  day: string;
  today: string;
  entries: Array<Omit<FoodEntry, "threadId">>;
  /** The day's totals, from the meals that are worked out. */
  totals: Totals;
  burned: number | null;
  burnedPartial: boolean;
  activeKcal: number | null;
  restingKcal: number | null;
  /** The day's kcal goal (the user's own, or worked out from the user's macros): what the food ring fills towards. Null without one. */
  target: number | null;
  /** The settings as they are now, with today's goals. */
  settings: FoodSettings;
  /** The goals in force on this day, as the user typed them, and the kcal goal the ring uses. */
  goals: FoodGoals;
  kcalGoal: number | null;
  /** The macros' kcal when all three are set, to show beside the user's own kcal goal. */
  macroKcal: number | null;
  /** What is left of each goal (negative when over), from the rounded figures. Null without that goal. */
  left: FoodGoals;
  ring: ReturnType<typeof foodRing>;
  /**
   * The 14 days that end on `day`, oldest first. goal is the kcal goal in force that day and
   * pg, cg and fg the macro goals, each null without one; carbs and fat are left out of an older server.
   */
  history: Array<{ d: string; eaten: number | null; burned: number | null; protein: number | null; carbs: number | null; fat: number | null; goal: number | null; pg: number | null; cg: number | null; fg: number | null }>;
};

export function foodDay(log: FoodLog, apple: AppleHealthSnapshot, day: string, today: string): FoodDay {
  const ready = (on: string) => log.entries.filter((entry) => entry.day === on && entry.state === "ready");
  const entries = log.entries.filter((entry) => entry.day === day).sort((a, b) => a.time.localeCompare(b.time))
    .map(({ threadId: _thread, ...rest }) => rest);
  const totals = totalsOf(ready(day).flatMap((entry) => entry.items));
  const energy = burnedOn(apple, day, today);
  const history = dayKeys(day, 14).map((d) => {
    const eaten = ready(d);
    const sum = totalsOf(eaten.flatMap((entry) => entry.items));
    const goals = goalsOn(log, d);
    const any = eaten.length > 0;
    return {
      d, eaten: any ? sum.kcal : null, burned: burnedOn(apple, d, today).burned, protein: any ? sum.protein : null, carbs: any ? sum.carbs : null, fat: any ? sum.fat : null,
      goal: kcalGoalOf(goals), pg: goals.protein, cg: goals.carbs, fg: goals.fat,
    };
  });
  const goals = goalsOn(log, day);
  const kcalGoal = kcalGoalOf(goals);
  const any = entries.some((entry) => entry.state === "ready");
  return {
    ok: true, day, today, entries, totals, burned: energy.burned, burnedPartial: energy.partial,
    activeKcal: energy.active, restingKcal: energy.resting,
    target: kcalGoal,
    settings: mergeSettings(log.settings, {}), goals, kcalGoal, macroKcal: kcalFromMacros(goals), left: leftOf(totals, goals),
    ring: foodRing(any ? totals.kcal : null, kcalGoal), history,
  };
}

/** The food part of the widget's feed: today's kcal and macros against today's goals, and the burned energy as information. */
export function foodNow(log: FoodLog, apple: AppleHealthSnapshot, today: string) {
  const day = foodDay(log, apple, today, today);
  const any = day.entries.some((entry) => entry.state === "ready");
  return {
    eaten: any ? day.totals.kcal : null, burned: day.burned, burnedPartial: day.burnedPartial,
    protein: any ? day.totals.protein : null, proteinGoal: day.goals.protein,
    carbs: any ? day.totals.carbs : null, fat: any ? day.totals.fat : null,
    goals: day.goals, kcalGoal: day.kcalGoal, left: day.left, ring: day.ring,
  };
}

// MARK: - Requests

export const isoDay = z.string().regex(/^\d{4}-\d{2}-\d{2}$/);
export const foodRequest = z.discriminatedUnion("op", [
  z.object({ op: z.literal("add"), text: z.string().trim().max(1000).default(""), meal: z.enum(meals).optional(), at: z.iso.datetime({ offset: true }).optional(), photo: z.string().max(4 * 1024 * 1024).optional() }).strict(),
  z.object({ op: z.literal("edit"), id: z.string().min(1).max(64), items: z.array(foodItem).min(1).max(40).optional(), meal: z.enum(meals).optional() }).strict(),
  z.object({ op: z.literal("delete"), id: z.string().min(1).max(64) }).strict(),
  // Every field may be left out, and a field left out keeps its value: an older phone sends only proteinGoal and kcalOffset.
  z.object({
    op: z.literal("settings"),
    proteinGoal: z.number().finite().min(0).max(1000).nullable().optional(),
    kcalOffset: z.number().finite().min(-5000).max(5000).optional(),
    kcalGoal: z.number().finite().min(0).max(10_000).nullable().optional(),
    carbsGoal: z.number().finite().min(0).max(2000).nullable().optional(),
    fatGoal: z.number().finite().min(0).max(1000).nullable().optional(),
  }).strict(),
]);
export type FoodRequest = z.infer<typeof foodRequest>;
