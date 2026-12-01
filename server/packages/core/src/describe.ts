// Describe a past workout (contract addendum 1): the shape of the worker's answer and the checks it must
// pass before it is stored. Pure: no files, no network.
import { z } from "zod";
import { equipments } from "./workouts";

/** At most this many descriptions are worked on in one local day; more fail with a plain reason. */
export const describeDayLimit = 20;
export const dayLimitReason = `${describeDayLimit} workouts have been worked out today, the most for one day. Send it again tomorrow.`;
export const failedChecksReason = "The answer did not pass its checks";
/** Addendum 2: the two new reasons for state "failed". */
export const noWorkoutReason = "NavFit found no workout in the pictures.";
export const picturesGoneReason = "The pictures are no longer kept; send them again.";

const name = z.string().trim().min(1).max(80);
const line = z.string().trim().min(1).max(300);
export const workoutSet = z.object({
  kind: z.enum(["warmup", "work"]),
  kg: z.number().min(0).max(1000).optional(),
  reps: z.number().int().min(1).max(1000).optional(),
  seconds: z.number().int().min(1).max(86_400).optional(),
}).strict();
export const workoutItem = z.object({
  exerciseName: name,
  equipment: z.enum(equipments).optional(),
  supersetGroup: z.string().trim().min(1).max(20).optional(),
  note: line.optional(),
  sets: z.array(workoutSet).min(1).max(20),
}).strict();
/** What the worker must answer, and what a ready description carries as `result`. */
export const workoutAnswer = z.object({
  name,
  note: line.optional(),
  confidence: z.enum(["low", "medium", "high"]),
  assumptions: line,
  items: z.array(workoutItem).min(1).max(30),
}).strict();
export type WorkoutAnswer = z.infer<typeof workoutAnswer>;

/**
 * What the worker must answer for a description with pictures: `found` says whether the pictures hold a
 * workout at all. With `found: false` the rest is left out and the description fails with
 * noWorkoutReason (not retried); with `found: true` the rest is a workout answer as above.
 */
export const workoutPicturesAnswer = z.object({
  found: z.boolean(),
  name: name.optional(),
  note: line.optional(),
  confidence: z.enum(["low", "medium", "high"]).optional(),
  assumptions: line.optional(),
  items: z.array(workoutItem).max(30).optional(),
}).strict();

/** Object keys whose value is null are left out (a field not said is a field left out). */
function withoutNulls(value: unknown): unknown {
  if (Array.isArray(value)) return value.map(withoutNulls);
  if (value && typeof value === "object") return Object.fromEntries(Object.entries(value).filter(([, v]) => v !== null).map(([k, v]) => [k, withoutNulls(v)]));
  return value;
}

const units: Record<string, number> = {
  zero: 0, one: 1, two: 2, three: 3, four: 4, five: 5, six: 6, seven: 7, eight: 8, nine: 9, ten: 10, eleven: 11, twelve: 12,
  thirteen: 13, fourteen: 14, fifteen: 15, sixteen: 16, seventeen: 17, eighteen: 18, nineteen: 19,
};
const tens: Record<string, number> = { twenty: 20, thirty: 30, forty: 40, fifty: 50, sixty: 60, seventy: 70, eighty: 80, ninety: 90 };

/**
 * Every number in the user's words: digits ("24", "22.5", "22,5", "1,000"), "and a half" after a number, and
 * English number words up to the hundreds ("twenty four", "a hundred and ten"), as dictation writes them.
 */
export function numbersInText(text: string): number[] {
  const found = new Set<number>();
  const lower = text.toLowerCase();
  for (const hit of lower.matchAll(/(\d+)(?:([.,])(\d+))?(\s+and\s+a\s+half|\s*½)?/g)) {
    const whole = Number(hit[1]);
    const add = (n: number) => { found.add(n); if (hit[4]) found.add(n + 0.5); };
    add(whole);
    if (hit[3] !== undefined) {
      add(Number(`${hit[1]}.${hit[3]}`));
      if (hit[2] === "," && hit[3].length === 3) add(Number(`${hit[1]}${hit[3]}`));
      found.add(Number(hit[3]));
    }
  }
  const words = lower.split(/[^a-z½]+/).filter(Boolean);
  let value: number | null = null;
  const close = (i: number) => {
    if (value === null) return;
    found.add(value);
    if (words[i] === "and" && words[i + 1] === "a" && words[i + 2] === "half") found.add(value + 0.5);
    value = null;
  };
  for (let i = 0; i < words.length; i++) {
    const word = words[i]!;
    if (word in units) value = (value ?? 0) + units[word]!;
    else if (word in tens) value = (value ?? 0) + tens[word]!;
    else if (word === "hundred") value = (value ?? 1) * 100;
    else if (word === "a" && words[i + 1] === "hundred") value = value ?? 1;
    else if (word === "and" && value !== null && value % 100 === 0 && value > 0 && (words[i + 1]! in units || words[i + 1]! in tens)) continue;
    else close(i);
  }
  close(words.length);
  return [...found];
}

export const poundsInText = (text: string) => /\b(lbs?|pounds?)\b/i.test(text);
const kgPerPound = 0.45359237;

/** True when a weight in the answer is one of the user's numbers, or (only when the user said pounds) one of them in kilograms. */
export function weightWasSaid(kg: number, said: number[], pounds: boolean): boolean {
  if (kg === 0) return true;
  if (said.some((n) => Math.abs(n - kg) < 0.005)) return true;
  if (!pounds) return false;
  return said.some((n) => { const converted = n * kgPerPound; return Math.abs(converted - kg) <= Math.max(0.25, converted * 0.015); });
}

/**
 * The checks before a described workout is stored: the addendum's shape and limits, no set without a
 * weight, reps or time, names of 1 to 80 characters, an answer that is not empty, weights rounded to two
 * decimals, and no weight that is not in the user's words (a guard against invented weights). The value is the
 * answer as stored, or the reason it was refused (sent back to the worker for its one retry).
 */
export function checkWorkoutAnswer(output: unknown, text: string, options: { weightGuard?: boolean } = {}): { value: WorkoutAnswer } | { problem: string } {
  const weightGuard = options.weightGuard ?? true;
  if (!output || typeof output !== "object" || Array.isArray(output)) return { problem: "The answer is not a JSON object for the schema." };
  const parsed = workoutAnswer.safeParse(withoutNulls(output));
  if (!parsed.success) return { problem: "The answer does not match the shape: " + parsed.error.issues.slice(0, 3).map((i) => `${i.path.join(".") || "root"} ${i.message}`).join("; ") };
  const answer = parsed.data;
  const said = numbersInText(text);
  const pounds = poundsInText(text);
  for (const [i, item] of answer.items.entries()) {
    for (const [j, set] of item.sets.entries()) {
      if (set.kg === undefined && set.reps === undefined && set.seconds === undefined) {
        return { problem: `items.${i} (${item.exerciseName}) set ${j + 1} has no weight, reps or time. Every set needs at least one of kg, reps or seconds.` };
      }
      if (set.kg !== undefined) {
        set.kg = Math.round(set.kg * 100) / 100;
        if (weightGuard && !weightWasSaid(set.kg, said, pounds)) {
          return { problem: `items.${i} (${item.exerciseName}) set ${j + 1} has ${set.kg} kg, a weight that is not in the user's words. Leave a weight out when the user did not say it, and say so in assumptions.` };
        }
      }
    }
  }
  return { value: answer };
}

/**
 * The checks for a description with pictures (addendum 2): `found: false` ends the description as failed
 * with noWorkoutReason and is not retried; otherwise every check above stays, except the guard against
 * invented weights (it compares weights with the user's words, and a screenshot has no words). The stored result
 * has the same shape as one from words alone (no `found`).
 */
export function checkPicturesAnswer(output: unknown, text: string): { value: WorkoutAnswer } | { problem: string } | { failed: string } {
  if (!output || typeof output !== "object" || Array.isArray(output)) return { problem: "The answer is not a JSON object for the schema." };
  const { found, ...rest } = withoutNulls(output) as Record<string, unknown>;
  if (found === false) return { failed: noWorkoutReason };
  if (found !== true) return { problem: "The answer must say found: true or false." };
  return checkWorkoutAnswer(rest, text, { weightGuard: false });
}
