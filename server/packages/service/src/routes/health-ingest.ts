// The phone's health/ingest route. It never makes a token file; with none every upload gets a 503.
import { appleHealthImport, type AppleHealthDay, type AppleHealthSnapshot } from "@navaigate/navfit-core/health-data";
import { healthIngestLimit, mergeHealthDays } from "@navaigate/navfit-core/ingest";
import { readToken, sameToken, type Also } from "../token";

type Store = { snapshot(): AppleHealthSnapshot; save(days: AppleHealthDay[]): AppleHealthSnapshot };
type Options = Store & { tokenFile?: string; also?: Also };

const reply = (status: number, body: unknown, headers: Record<string, string> = {}) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json", ...headers } });
const refuse = (status: number, error: string, headers?: Record<string, string>) => reply(status, { ok: false, error }, headers);

async function readBounded(request: Request) {
  const reader = request.body?.getReader();
  const chunks: Uint8Array[] = [];
  let length = 0;
  if (reader) {
    for (;;) {
      const part = await reader.read();
      if (part.done) break;
      length += part.value.length;
      if (length > healthIngestLimit) {
        await reader.cancel();
        return null;
      }
      chunks.push(part.value);
    }
  }
  return Buffer.concat(chunks).toString("utf8");
}

export function createHealthIngest({ tokenFile, also, snapshot, save }: Options) {

  async function handle(request: Request): Promise<Response> {
    const expected = tokenFile ? readToken(tokenFile) : null;
    if (!expected) return refuse(503, "Health upload is not set up on this server.");
    const header = request.headers.get("authorization") ?? "";
    const given = /^Bearer\s+(\S+)\s*$/i.exec(header)?.[1];
    if (!given || (!sameToken(given, expected) && !also?.(request)))
      return refuse(401, "Missing or wrong token.", { "www-authenticate": "Bearer" });

    if (!/^application\/json\b/i.test(request.headers.get("content-type") ?? ""))
      return refuse(415, "Send the summaries as JSON.");
    const declared = Number(request.headers.get("content-length"));
    if (Number.isFinite(declared) && declared > healthIngestLimit) return refuse(413, "The upload is larger than 1 MB.");
    const text = await readBounded(request);
    if (text === null) return refuse(413, "The upload is larger than 1 MB.");

    let json: unknown;
    try { json = JSON.parse(text); } catch { return refuse(400, "The upload is not valid JSON."); }
    const parsed = appleHealthImport.safeParse(json);
    if (!parsed.success) return refuse(400, "The upload does not match the daily summary shape.");

    const merged = mergeHealthDays(snapshot()?.days ?? [], parsed.data.days);
    try {
      save(merged);
    } catch {
      return refuse(500, "The summaries could not be saved.");
    }
    return reply(200, { ok: true, days: merged.length, received: parsed.data.days.length });
  }

  return { handle };
}
