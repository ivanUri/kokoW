import { copyFileSync, mkdirSync, existsSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..", "..");
const source = resolve(root, "koko-app", "generated", "api.ts");
const destination = resolve(dirname(fileURLToPath(import.meta.url)), "..", "src", "generated", "api.ts");

if (!existsSync(source)) {
  if (!existsSync(destination)) {
    throw new Error(`Missing ${source}; run zig build generate in koko-app first`);
  }
  console.warn(`Backend source is not present; keeping checked-in generated client at ${destination}`);
} else {
  mkdirSync(dirname(destination), { recursive: true });
  copyFileSync(source, destination);
  console.log(`Synced generated API client to ${destination}`);
}
