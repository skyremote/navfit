# The formula card

NavFit's own Sleep (s1), Recovery (v3) and Strain (t2) come from the Oura ring and the Apple Watch together, and each comes with a "Built from" line that says which devices went into it. The rules live in `server/packages/core/src/scores.ts` (Sleep, Recovery v3, Strain) and `server/packages/core/src/recovery.ts` (Recovery v2, which v3 builds on). Nothing here is medical advice: every score describes your own numbers against your own usual.

## Nights

Ring and Watch nights are matched by the hours they cover, never by their date alone, because Oura files some evening sleeps under the next date. A ring night takes the Watch night (filed a day either side, or the same day) that overlaps it most, and each Watch night is used once. A Watch part night that a longer Watch night of the same hours replaced is left out.

The Watch counts only when it was worn all night: at least 70% of the ring's time asleep, and the two windows sharing at least 70% of the longer one. Otherwise the night is the ring's alone ("Oura ring (Watch not worn all night)"). With no ring night, the Watch stands alone ("Apple Watch only"). The Watch's older split field `watchSleepSeconds` is never scored.

## Sleep s1

0 to 100. Each part is a straight line between its two ends. Inside the score the two devices' readings are blended by the shares below, but every reading on screen names each device ("7h 19m ring, 8h 11m Watch"), and every single figure of time asleep, in the words and on the tiles, is the ring's when it recorded the night.

| Part | Weight | Ring / Watch | 0 at | 100 at |
|---|---|---|---|---|
| Time asleep | 0.40 | 0.5 / 0.5 | 3 h | 8 h (a fixed need, never your usual) |
| Deep and REM share of sleep | 0.15 | 0.6 / 0.4 | 15% | 40% |
| Efficiency (asleep over in bed) | 0.10 | 0.6 / 0.4 | 65% | 90% |
| Awake after falling asleep (the ring's awake time less its latency) | 0.15 | 0.6 / 0.4 | 90 min | 15 min |
| Bedtime against the median of your last 14 nights (at least 5) | 0.10 | 0.5 / 0.5 | 240 min off | 30 min off |
| Wake time, the same | 0.10 | 0.5 / 0.5 | 240 min off | 30 min off |

Missing parts drop out and their weight is shared out again; time asleep must be there. Bands: 85 and over Excellent, 70 Good, 55 Fair, 40 Low, under 40 Very low. When Sleep is Fair or lower, the day's written summary must name the score with its band and its two main reasons (the parts that cost the most), or the checker refuses the words.

## Recovery v3

1 to 99, where your middle night reads 75.

It keeps v2's five signals, their weights (heart rate variability 0.25, sleeping heart rate 0.25, time asleep 0.20, breathing 0.15, temperature 0.15), v2's baselines (the previous 60 valid nights within 90 days, at least 14, nights marked ill left out, the median and 1.4826 times the median absolute deviation, with v2's floors), the 0.6 minimum weight with heart rate variability or heart rate present, and v2's mapping (centred on the last 60 nights' combined strain).

What v3 adds: each device is measured against its own baseline, and per signal the devices present are blended:

| Signal | Ring | Watch |
|---|---|---|
| Heart rate variability | 0.8 | 0.2 |
| Sleeping heart rate | 0.6 | 0.4 |
| Time asleep | 0.5 | 0.5 |
| Breathing | 0.5 | 0.5 |
| Temperature | 0.6 | 0.4 |

The Watch's inputs are the night's heart rate variability (SDNN), its mean heart rate asleep, its whole-night time asleep, its breathing rate and its wrist temperature (absolute, against its own usual). The source is "b" when a Watch reading went into a part, "r" for the ring alone and "w" for the Watch alone. The Watch needs 14 nights of its own first; until then the line reads "Oura ring (Watch history still building)". On ring-only nights v3 gives the same number as v2.

## Strain t2

0 to 100.

- **Resting heart rate:** the median of the Watch's resting heart rate over the 90 days before (at least 7 days), else 60.
- **Maximum heart rate:** over the 180 days up to the day, each day's top is the highest 10 bpm band with at least 2 minutes in it, taken at its middle (195 for 190 or more). The second-highest day's top is used, and never less than resting plus 60, or 170; with fewer than 2 such days, 185.
- **Zones** by heart-rate reserve (Karvonen): a band whose middle sits at 50, 60, 70, 80 or 90% of the reserve above resting is zone 1 to 5.
- **Points:** minutes in each zone times the zone number, plus each finished NavFit session's minutes times its effort divided by 5 (effort 5 when none was given), plus steps divided by 200.
- **Mapping** against your own last 90 days that have heart-rate bands (at least 14, else a usual day of 120 points and a hard day of 400): up to the median day, 50 times points over the median; above it, 50 plus 40 times ln(points over median) over ln(95th percentile over median), at most 100. So your usual day reads 50 and your 95th-percentile day reads 90.
- **Fallback:** a day with under 6 hours of Watch heart rate, or no bands, uses Strain v1: half from steps (10,000 fill it) and half from workout minutes (60 fill it).

## Versions

`/health/now` answers with `versions`: `{ "sleep": "s1", "recovery": "v3", "strain": "t2" }`. The shown Recovery is one constant, `shownRecovery` in `server/packages/core/src/scores.ts`. v2 is still worked out beside v3 and kept in the recovery audit; set the constant to `"v2"` and rebuild the server to show v2 again.
