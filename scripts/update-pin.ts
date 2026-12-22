/** Point new projects at a pushed KokoW revision: node scripts/update-pin.ts <commit>. */
import { execFileSync } from "node:child_process";
import { readFileSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const commit = process.argv[2] ?? "";
if (!/^[0-9a-f]{40}$/.test(commit)) {
  console.error("usage: node scripts/update-pin.ts <40-character commit>");
  process.exit(1);
}
const url = `https://github.com/ivanUri/kokoW#${commit}`;
// `zig fetch` downloads the revision and prints the content hash Zig verifies.
const hash = execFileSync(process.env.ZIG ?? "zig", ["fetch", `git+${url}`], { encoding: "utf8" }).trim();

const path = fileURLToPath(new URL("../tools/cli/src/main.zig", import.meta.url));
let source = readFileSync(path, "utf8");
for (const [name, value] of [["pinned_framework", url], ["pinned_framework_hash", hash]]) {
  const line = new RegExp(`const ${name} = "[^"]*";`);
  if (!line.test(source)) throw new Error(`${name} not found in ${path}`);
  source = source.replace(line, `const ${name} = "${value}";`);
}
writeFileSync(path, source);
console.log(`Pinned ${commit} (${hash})`);
