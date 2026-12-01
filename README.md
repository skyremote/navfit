# NavFit

So NavFit takes an Oura ring and an Apple Watch, both worn on the same night, and works out your own Sleep, Recovery and Strain scores from the two of them together, and each device is measured against its own usual, so the ring is never judged by the Watch's numbers or the other way round. Sleep comes from six parts of the night, Recovery from five signals against your last 60 nights, and Strain from your Watch heart-rate zones and your steps, and every reading on screen tells you which device it came from, for example "7h 19m ring, 8h 11m Watch". It's an iPhone app, an Apple Watch app and a home screen widget, with a small server you run yourself in Docker, and that server is the only place your data goes. All the formulas are written down in [docs/formulas.md](docs/formulas.md), so you can see exactly why you got the number you got, and change it if you think we've got it wrong.

| Folder | What it is |
|---|---|
| `app/` | The Xcode project (made from `project.yml` with XcodeGen): the iPhone app, the Watch app and the widget, with their tests. |
| `server/` | The server (Node and TypeScript): `packages/core` holds the score rules, `packages/service` the app, the worker and their tests. |
| `docs/` | The formula card. |

## What you need

- An Oura ring and an Oura account. Without one, NavFit still works from the Watch alone.
- An Apple Watch and an iPhone on iOS 17 or later (watchOS 10 or later on the Watch).
- A Mac with Xcode 27 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).
- An Apple developer account added to Xcode (Xcode > Settings > Accounts). A free Apple ID can put the app on your own phone, but the app then stops opening after 7 days until you run it from Xcode again; a paid Apple Developer Program membership avoids that.
- A machine that runs Docker all the time (a home server, a NAS or a small cloud machine), and a way to reach it from your phone over https: a reverse proxy with a certificate, or a tunnel.
- For the day's written summary and the food estimates from a photo: a Claude subscription and Claude Code. This part is optional.

## Build the app

1. Copy the signing file, which is the only file you change:

   ```sh
   cd app
   cp Config/Signing.example.xcconfig Config/Signing.xcconfig
   ```

   In `Config/Signing.xcconfig`, put your 10-character team id after `DEVELOPMENT_TEAM` (Xcode shows it under Settings > Accounts > your Apple ID) and a reverse domain of your own after `BUNDLE_ID_PREFIX`, for example `com.yourname`. The app's id, the widget's, the Watch app's and the Keychain group they share are all made from these two values. `Config/Signing.xcconfig` is ignored by git.

2. Make the Xcode project with `xcodegen` (run it again whenever `project.yml` changes), open `BBHealth.xcodeproj`, choose the `BBHealth` scheme and your iPhone, and press Run. The Watch app goes onto the paired Watch with it. If the phone says the developer is not trusted, open Settings > General > VPN & Device Management and trust your Apple ID.

3. In NavFit's Settings tab, type your server's address (only the name, for example `navfit.example.com`), save it, paste the phone token (see below), then press Allow Health access and Sync now. The first sync sends the last 365 days of daily totals.

4. Add the widget: hold an empty spot on the home screen, tap Edit, then Add Widget, and pick NavFit.

The unit tests run in the simulator without signing (copy the signing file first):

```sh
xcodebuild test -project BBHealth.xcodeproj -scheme BBHealth -only-testing:BBHealthTests \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' CODE_SIGNING_ALLOWED=NO
xcodebuild test -project BBHealth.xcodeproj -scheme NavFitWatch \
  -destination 'platform=watchOS Simulator,name=Apple Watch Series 12 (46mm)' CODE_SIGNING_ALLOWED=NO
```

To look around with made-up data in the simulator, launch the app with `-NavFitSample YES`.

## Run the server

Everything below runs in `server/`. First make the folders and the tokens. The container runs as user 1000, so the data and backup folders belong to it:

```sh
cd server
cp .env.example .env
mkdir -p navfit-data/data/oura navfit-data/backups navfit-data/secrets/app navfit-data/secrets/worker
openssl rand -hex 32 > navfit-data/secrets/app/phone.token    # the token you paste into the app
openssl rand -hex 32 > navfit-data/secrets/app/worker.token   # only the worker uses it
chmod 600 navfit-data/secrets/app/*.token
sudo chown -R 1000:1000 navfit-data
docker compose up -d --build
```

`.env.example` lists every setting with a line on what it does: where the data lives (`NAVFIT_DIR`), the time zone (`TZ`), which addresses the two listeners open on, Oura on or off, and whether a Cloudflare tunnel is in front. No secret goes in `.env`.

The server has two listeners. Port 8080 is the public one, with the phone's five routes, and that is the one you put your https proxy or tunnel in front of, so your phone reaches it at `https://<your address>`. Port 8091 is for your home network only, for the worker, the Oura sign-in and `/admin/export`, and you should never forward it to the internet. `curl http://localhost:8080/healthz` says whether the server is up.

The tokens: the phone token opens the phone's routes and the worker token opens the job queue. Each one is a plain file of at least 32 characters, read on every request, so a new one works at once. `secrets/app/reader-tokens.json`, `admin-tokens.json` and `clients.json` are optional and hold SHA-256 hashes only, for read-only clients, the export and named clients. The server makes a backup of the data every night in `navfit-data/backups` and keeps the newest 30.

**The worker (optional).** It writes the few lines under the rings each morning and works out meals from a photo or a sentence, and it does that with Claude Code on your own Claude subscription, never an API key (it refuses to start if it finds one). This repository ships no sign-in, so you bring your own: run `claude setup-token` on any machine where Claude Code is signed in, save the token it prints as `navfit-data/secrets/worker/claude.oauth` (owner 1000, mode 600), and start it with `docker compose --profile thinking up -d`. The worker can reach `api.anthropic.com` and nothing else, and it never sees your data files.

For development without Docker, see [server/README.md](server/README.md).

## Connect Oura

NavFit reads Oura with your own Oura developer app, so the keys are yours and stay on your server.

1. Sign in at [developer.ouraring.com](https://developer.ouraring.com), create an application, and add this redirect address to it: `https://<your address>/oura/callback`, the same address your phone uses. If your server has no https address yet, `http://localhost:8091/oura/callback` also works on the server's side, as long as you open the sign-in in a browser on the machine running Docker and Oura accepts that address for your application.

2. Put the application's keys and the same redirect address in `navfit-data/data/oura/oura.env` (owner 1000, mode 600):

   ```
   OURA_CLIENT_ID=your client id
   OURA_CLIENT_SECRET=your client secret
   OURA_REDIRECT_URI=https://<your address>/oura/callback
   ```

3. Set `NAVFIT_OURA=on` in `.env` and run `docker compose up -d`.

4. On your home network, open `http://<server's home address>:8091/oura/connect` in a browser. It sends you to Oura, you allow the daily data, and Oura sends you back to `/oura/callback`, which says "Oura is connected". The server keeps the tokens in `data/oura/oura.tokens.json`, renews them itself, and keeps each answer for 15 minutes before asking Oura again (a pull down on the phone asks sooner, at most once a minute). `/oura/connect` is on the home-network listener only, so nobody on the internet can start a sign-in.

## How the scores work

The full card, with every weight and both ends of every line, is in [docs/formulas.md](docs/formulas.md). In short:

- **Sleep (s1)**, 0 to 100: time asleep against a fixed 8 hours, deep and REM share, efficiency, time awake after falling asleep, and bedtime and wake time against your own last 14 nights. Ring and Watch nights are matched by the hours they cover, and the Watch counts only when it was worn all night.
- **Recovery (v3)**, 1 to 99: heart rate variability, sleeping heart rate, time asleep, breathing and temperature, each device against its own usual over your last 60 nights, blended signal by signal, so your middle night reads 75.
- **Strain (t2)**, 0 to 100: minutes in each Apple Watch heart-rate zone (Karvonen, from your own resting and maximum heart rate), NavFit strength sessions and steps, against your own last 90 days, so your usual day reads 50 and your 95th-percentile day 90.

## Not medical advice

NavFit describes your own numbers against your own usual. It is not a medical device, and nothing it shows is medical advice.

## Licence

MIT. See [LICENSE](LICENSE).

The licence covers the code. The NavAIgate name and the app icon are not covered, so a build you publish yourself needs its own name and icon.
