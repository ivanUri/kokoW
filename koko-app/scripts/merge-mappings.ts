import { readFileSync, writeFileSync } from "node:fs";

type Mapping = { mapping_version: number; idl: { interface: string }; operations: unknown[] };

const args = process.argv.slice(2);
const value = (name: string): string => {
  const index = args.indexOf(name);
  if (index < 0 || !args[index + 1]) throw new Error(`missing ${name}`);
  return args[index + 1];
};

const health = JSON.parse(readFileSync(value("--health"), "utf8")) as Mapping;
const watch = JSON.parse(readFileSync(value("--watch"), "utf8")) as Mapping;
if (health.mapping_version !== 1 || watch.mapping_version !== 1) throw new Error("unsupported mapping version");
const operations = [...health.operations, ...watch.operations];
const routes = new Set<string>();
for (const operation of operations as Array<{ method: string; path: string }>) {
  const route = `${operation.method} ${operation.path}`;
  if (routes.has(route)) throw new Error(`duplicate route: ${route}`);
  routes.add(route);
}
writeFileSync(value("--output"), JSON.stringify({
  mapping_version: 1,
  idl: { interface: "KokoAppService" },
  operations,
}, null, 2) + "\n");
