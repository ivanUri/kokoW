/** Remove erasable TypeScript syntax for a modern browser. No npm install required. */
import { readFileSync, writeFileSync } from "node:fs";
import { stripTypeScriptTypes } from "node:module";

const [, , source, output] = process.argv;
if (!source || !output) throw new Error("Usage: node compile-web.ts <app.ts> <app.js>");
const js = stripTypeScriptTypes(readFileSync(source, "utf8"), { mode: "strip" });
writeFileSync(output, js, "utf8");
