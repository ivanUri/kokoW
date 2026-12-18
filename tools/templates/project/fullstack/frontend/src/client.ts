import { HealthServiceClient } from "../../generated/health.ts";
export type { HealthOutput as Health } from "../../generated/health.ts";

export function health(baseUrl = "http://127.0.0.1:8080") {
  return new HealthServiceClient({ baseUrl }).health();
}
