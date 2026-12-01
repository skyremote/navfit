# navfit-server

NavFit's server: the phone's five routes, the stores, the job queue for the worker, and the timers. To run it with Docker, follow "Run the server" in the [main README](../README.md). This page is for working on the code.

## What each part is for

| Path | What it is |
|---|---|
| `packages/core` | `@navaigate/navfit-core`: the pure rules and zod shapes (Sleep, Recovery and Strain, the health views, food and its goals, the summary facts and checker, the workouts merge and feed). Only zod; no Node built-ins, so a dashboard in a browser can use it too. |
| `packages/service/src/main.ts` | The app: two listeners, the stores, the job queue and the timers. |
| `packages/service/src/worker-main.ts` | The worker: leases a job, runs `claude -p` with no tools on your own subscription, posts the answer, and checks its sign-in once a day. |
| `packages/service/src/worker-test-main.ts` | A one-hour check of the worker's sign-in, run inside the worker's container. |
| `packages/service/src/routes/` | The phone's routes. |
| `packages/service/prompts/` | The worker's prompts for food, summaries and described workouts. |
| `Dockerfile`, `compose.yaml` | One image for the app and the worker; the app, the worker and its proxy. |
| `deploy/egress/` | The proxy that lets the worker reach `api.anthropic.com` and nothing else. |

## The two listeners

| Listener | Port | Serves |
|---|---|---|
| Public (behind your https proxy or tunnel) | 8080 | `/health/ingest`, `/health/now`, `/health/days`, `/health/food`, `/health/workouts`, `/reader/card`, `/healthz`, `/oura/callback` |
| Home network | 8091 | `/reader/card`, `/healthz` (the detail), `/internal/jobs/lease`, `/internal/jobs/:id/result`, `/internal/jobs/:id/fail`, `/internal/worker/status`, `/admin/export`, `/oura/connect`, `/oura/callback`, and the five phone routes (unless `NAVFIT_LAN_PHONE=off`) |

`/internal/*`, `/admin/export` and `/oura/connect` are on the home-network listener only, so the internet can never reach them. The public `/healthz` answers only `{ok, service, version, ingest}`; `ingest` (`{"watchNight": 1, "hrBands": 1}`) tells the phone that `/health/ingest` stores the Watch's whole night and the heart-rate bands, so it sends its last 120 days with them once.

**Tokens.** The phone token (`secrets/phone.token`, at least 32 characters) opens the five phone routes. Named clients in `secrets/clients.json` (`{"laptop": {"sha256": "...", "scopes": ["health", "reader"]}}`, hashes only, read again when the file changes, `revoked` to stop one) open the phone routes with `health` and `/reader/card` with `reader`. `reader-tokens.json` and `admin-tokens.json` hold `{"name": {"sha256": "..."}}` for `/reader/card` and `/admin/export`. The request log names the client, never the token. Ten failed sign-ins a minute lock out one address (the socket address, or Cloudflare's `CF-Connecting-IP` with `NAVFIT_BEHIND_CLOUDFLARE=on`); a request with a valid token is never locked out.

**Start-order safety.** The recovery record and the summaries are written only from a ready Oura snapshot, a record with fewer inputs never replaces a kept one, and the stores skip writes that would not change their bytes. A start with Oura off, or before Oura's first check, leaves every store as it was.

## Described workouts and their pictures

`POST /health/workouts` may carry `describe` (at most 5): the user's words about a workout already done, with its start and end. Each new or changed description is stored as `working` and becomes a `workout` job in the same queue as meals and summaries (at most 20 a local day). The worker answers with exercises and sets (`prompts/workout.md`); the answer is checked before it is stored (shape and limits, no empty set, names of 1 to 80 characters, and no weight that is not in the user's words, with pounds converted only when the user said lb or pounds), retried once with the reason, then `failed`. Every change of state gives the description a new `rev`, so `GET /health/workouts?after=<rev>` shows it. A tombstone withdraws a description and drops its job.

A description may carry 1 to 6 JPEGs as base64 (each at most 1,048,576 bytes), sent in a request of its own of up to 9,000,000 bytes; the token is checked before the body is read. The pictures are files in `data/describe-pictures/` (owner-only), never in the workouts store, the feed, the card or a log, and an hourly sweep deletes any older than 7 days. The worker reads them only for its job and sends them with `prompts/workout-pictures.md`; an answer of `found: false` ends the description with "NavFit found no workout in the pictures."

## The summary follows the night

The few lines under the rings are written once last night's score exists (the Watch's whole night that ended on the day, or the ring's night with 200 steps on the day, never a clock time), and again after each new workout, at most three times a day. Each version keeps the two numbers it was written from (`basis`: Recovery and the minutes asleep). When last night's Recovery moves by 3 points or its time asleep by 10 minutes, the version is withdrawn (kept on disk, marked) and the day's summary is written again within the three; the feeds leave such a version out even before that.

## Settings

| Variable | Default | What |
|---|---|---|
| `NAVFIT_DATA` | `./data` | The stores: `apple-health-summaries.json`, `food-log.json`, `food-photos/`, `navfit-summaries.json`, `recovery-audit.json`, `navfit-workouts.json`, `jobs.json`, `describe-pictures/`, `logs/` |
| `NAVFIT_SECRETS` | `./secrets` | `phone.token`, `worker.token`, and the optional `reader-tokens.json`, `admin-tokens.json` and `clients.json` (hashes only) |
| `NAVFIT_BACKUPS` | `<data>/../backups` | The nightly `navfit-YYYY-MM-DD.tar.gz`, newest 30 kept |
| `NAVFIT_PUBLIC_PORT`, `NAVFIT_LAN_PORT`, `NAVFIT_HOST` | 8080, 8091, 0.0.0.0 | The listeners |
| `NAVFIT_LAN_PHONE` | on | `off` takes the five phone routes off the home-network listener |
| `NAVFIT_BEHIND_CLOUDFLARE` | off | `on` counts failed sign-ins on the public listener by `CF-Connecting-IP` |
| `NAVFIT_OURA` | off | `on` switches the Oura refresher on: it reads `data/oura/oura.env` (`OURA_CLIENT_ID`, `OURA_CLIENT_SECRET`, `OURA_REDIRECT_URI`) and `oura.tokens.json`, takes `data/oura.lock` (one refresher only) and reports its state in `/healthz` |
| `NAVFIT_INSTANCE` | the host name | The name the Oura lock is held under |
| `NAVFIT_TIMERS` | on | `off` stops the sweeps, the summary check and the nightly backup (for tests) |
| `NAVFIT_BACKUP_AT`, `NAVFIT_BACKUP_ZONE` | 03:30, the process's zone | When the nightly backup runs |
| `TZ` | | "Today" follows it. A phone may send `X-NavFit-Zone` instead. |

The worker reads `NAVFIT_APP`, `NAVFIT_WORKER_TOKEN_FILE`, `NAVFIT_CLAUDE_TOKEN_FILE` (the token from `claude setup-token`) and `NAVFIT_MODEL`. It refuses to start when `ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN`, `ANTHROPIC_BASE_URL` or an `apiKeyHelper` is present. `NAVFIT_WORKER_RUNNER=fake` with `NAVFIT_FAKE_OUTPUTS` answers from canned runs and never calls Claude; it is for tests only.

## Running the tests

Use Node 24 (`nvm use 24`).

```sh
npm ci
npm test             # every test (made-up data only)
npm run typecheck    # types
npm run build        # packages/service/dist/service.mjs and worker.mjs
```

The tests under `packages/service/test/ported/tests` came over from an earlier version of NavFit; small shims under their old file names point them at the code here. `tsc` leaves them out. Their made-up 60-day card for both devices is `packages/service/test/ported/tests/fixtures/navfit-both/card.json`.

## Running it on a Mac

```sh
npm run build
mkdir -p /tmp/nf/secrets && openssl rand -hex 32 > /tmp/nf/secrets/phone.token
NAVFIT_DATA=/tmp/nf/data NAVFIT_SECRETS=/tmp/nf/secrets NAVFIT_PUBLIC_PORT=18080 NAVFIT_LAN_PORT=18091 node packages/service/dist/service.mjs
```
