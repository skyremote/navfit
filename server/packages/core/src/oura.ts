// Oura's shapes: the snapshot the feeds read, the API rows the refresher reads, and the two pure helpers
// that turn a row into a day. The refresher itself (tokens, network) lives in the service, in oura.ts.
import { z } from "zod";

export const ouraCallbackPath = "/oura/callback";
export const historyDays = 365;
const metric = z.number().finite().nonnegative().nullable();

/** Oura's part scores for one day (its "contributors"), 0 to 100, by Oura's own names. Only the parts Oura gave. */
const partScores = z.record(z.string(), z.number().finite().min(0).max(100));
/**
 * The main sleep of one night, from Oura's `sleep` collection. Bedtimes are Oura's local times with
 * their offset ("2026-11-28T23:41:12+01:00"); durations are seconds; breathing is breaths a minute.
 */
const nightRow = z.object({
  bedStart: z.string().max(40), bedEnd: z.string().max(40),
  inBedSeconds: z.number().finite().nonnegative(), latencySeconds: z.number().finite().nonnegative(),
  deepSeconds: z.number().finite().nonnegative(), remSeconds: z.number().finite().nonnegative(),
  lightSeconds: z.number().finite().nonnegative(), awakeSeconds: z.number().finite().nonnegative(),
  breathing: z.number().finite().nonnegative(),
  // For NavFit recovery v2: the full-night average heart rate, the night's temperature deviation in °C
  // (below zero is cooler than usual), and the stages every five minutes (1 deep, 2 light, 3 REM, 4 awake).
  averageHeartRate: z.number().finite().nonnegative(), temperatureDeviation: z.number().finite(),
  phases: z.string().regex(/^[1-4]{1,400}$/),
}).partial();

const dailyRow = z.object({
  day: z.iso.date(),
  sleep: metric,
  readiness: metric,
  activity: metric,
  steps: metric,
  sleepSeconds: metric,
  hrv: metric,
  restingHeartRate: metric,
  stressSeconds: metric,
  // Added later and optional, so a day kept before them still fits; left out when Oura gave none.
  readinessParts: partScores.optional(),
  sleepParts: partScores.optional(),
  night: nightRow.optional(),
});
export const ouraSnapshotSchema = z.object({
  status: z.enum(["setup", "connect", "ready", "unavailable"]),
  checkedAt: z.iso.datetime().nullable(),
  days: z.array(dailyRow).max(historyDays),
  message: z.string().nullable(),
});
export const ouraStartSchema = z.object({ url: z.url() });
type Snapshot = z.infer<typeof ouraSnapshotSchema>;
type Day = z.infer<typeof dailyRow>;
/** The fields of a day that are not single readings: left out wherever the readings are listed. */
export type OuraDetail = "readinessParts" | "sleepParts" | "night";

export const tokenResponse = z.object({
  access_token: z.string().min(1),
  refresh_token: z.string().min(1),
  expires_in: z.number().positive(),
});
export const tokenFile = tokenResponse.extend({ expiresAt: z.number(), clientId: z.string() });
export type Tokens = z.infer<typeof tokenFile>;
export type Config = { clientId: string; secret: string; redirect: URL };
const nullable = metric.optional();
const score = z.number().min(0).max(100).nullable().optional();
const scoredDay = z.object({ day: z.iso.date(), score });
export const activity = scoredDay.extend({ steps: nullable });
// The newer fields never fail a whole page: an odd value is read as missing, so the scores still come through.
const soft = z.number().finite().nonnegative().nullish().catch(null);
const contributors = z.record(z.string(), z.number().finite().min(0).max(100).nullable()).nullish().catch(null);
export const partedDay = scoredDay.extend({ contributors, temperature_deviation: z.number().finite().nullish().catch(null) });
export const sleep = z.object({
  day: z.iso.date(), type: z.string().optional(), total_sleep_duration: nullable,
  average_hrv: nullable, lowest_heart_rate: nullable,
  bedtime_start: z.string().max(40).nullish().catch(null), bedtime_end: z.string().max(40).nullish().catch(null),
  time_in_bed: soft, latency: soft, deep_sleep_duration: soft, rem_sleep_duration: soft,
  light_sleep_duration: soft, awake_time: soft, average_breath: soft,
  average_heart_rate: soft,
  readiness: z.object({ temperature_deviation: z.number().finite().nullish().catch(null) }).nullish().catch(null),
  sleep_phase_5_min: z.string().max(400).nullish().catch(null),
});
export const stress = z.object({ day: z.iso.date(), stress_high: nullable });

/** Oura's contributors without the empty ones; undefined when none is left. */
export function ouraParts(contributors: Record<string, number | null> | null | undefined) {
  const kept = Object.entries(contributors ?? {}).filter((entry): entry is [string, number] => entry[1] !== null);
  return kept.length ? Object.fromEntries(kept) : undefined;
}

/** The night's bedtimes, stage lengths and breathing from one `sleep` row, leaving out what Oura did not give. */
export function ouraNight(row: z.infer<typeof sleep> | undefined): Day["night"] {
  if (!row) return undefined;
  const night: NonNullable<Day["night"]> = {};
  const clock = (text: string | null | undefined) => (text && /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}/.test(text) ? text : undefined);
  const put = <K extends keyof typeof night>(key: K, value: (typeof night)[K] | null | undefined) => { if (value !== null && value !== undefined) night[key] = value; };
  put("bedStart", clock(row.bedtime_start));
  put("bedEnd", clock(row.bedtime_end));
  put("inBedSeconds", row.time_in_bed);
  put("latencySeconds", row.latency);
  put("deepSeconds", row.deep_sleep_duration);
  put("remSeconds", row.rem_sleep_duration);
  put("lightSeconds", row.light_sleep_duration);
  put("awakeSeconds", row.awake_time);
  put("breathing", row.average_breath);
  put("averageHeartRate", row.average_heart_rate);
  put("temperatureDeviation", row.readiness?.temperature_deviation);
  put("phases", row.sleep_phase_5_min && /^[1-4]{1,400}$/.test(row.sleep_phase_5_min) ? row.sleep_phase_5_min : undefined);
  return Object.keys(night).length ? night : undefined;
}
