import { createHealthIngest as create } from "../../src/routes/health-ingest";
import { ensureHealthIngestToken } from "../../src/token";
export * from "@navaigate/navfit-core/ingest";
export { ensureHealthIngestToken, hasPhoneToken } from "../../src/token";
/** The service never makes the token file, so the shim does it for the tests. */
export function createHealthIngest(options: Parameters<typeof create>[0] & { tokenFile: string }) {
  ensureHealthIngestToken(options.tokenFile);
  return create(options);
}
