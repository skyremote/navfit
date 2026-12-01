// @navaigate/navfit-core: NavFit's pure rules and shapes, shared by the service and (later) a dashboard.
// Only zod; no files, no network, no Node built-ins (a test checks this).
export * from "./health-data";
export * from "./health-view";
export * from "./recovery";
export * from "./oura";
export * from "./ingest";
export * from "./health-now";
export * from "./health-days";
export * from "./food";
export * from "./summary";
export * from "./workouts";
// Both health-view and recovery have a median (the same sum); the health-view one is the package's.
export { median } from "./health-view";
export * from "./describe";
export * from "./scores";
