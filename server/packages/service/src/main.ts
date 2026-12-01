// The app container's entry point: both listeners, the timers, and a clean stop on SIGTERM.
import { serve } from "@hono/node-server";
import { createService } from "./service";
import { loadSettings } from "./settings";

const settings = loadSettings();
const service = createService(settings);
const say = (message: string) => console.log(JSON.stringify({ time: new Date().toISOString(), message }));

const servers = [
  serve({ fetch: service.publicApp.fetch, port: settings.publicPort, hostname: settings.host }, (info) => say(`Public listener on ${info.address}:${info.port}`)),
  serve({ fetch: service.lanApp.fetch, port: settings.lanPort, hostname: settings.host }, (info) => say(`LAN listener on ${info.address}:${info.port}`)),
];
if (settings.timers) service.startTimers();
say(`NavFit started. Data ${settings.dataRoot}, Oura ${settings.oura ? "on" : "off"}, zone ${Intl.DateTimeFormat().resolvedOptions().timeZone}.`);

let stopping = false;
function stop(signal: string) {
  if (stopping) return;
  stopping = true;
  say(`${signal}: stopping.`);
  service.stopTimers();
  let open = servers.length;
  for (const server of servers) server.close(() => { if (--open === 0) process.exit(0); });
  setTimeout(() => process.exit(0), 5000).unref();
}
process.on("SIGTERM", () => stop("SIGTERM"));
process.on("SIGINT", () => stop("SIGINT"));
