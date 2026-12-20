/** Enforce the repository architecture migration contract without packages. */
import { existsSync, readdirSync, readFileSync, statSync } from "node:fs";
import { dirname, extname, join, relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";

type ModuleRecord = {
  module_id: string;
  path: string;
  responsibility: string;
  public_api: string[];
  allowed_dependencies: string[];
  implementation_status: string;
  test_status: string;
  acceptance_criteria: string[];
  actual_evidence: string[];
  blockers: string[];
};

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const matrixPath = join(root, "docs/architecture/MODULE_MATRIX.json");
const jsonOutput = process.argv.includes("--json");
const errors: string[] = [];
const warnings: string[] = [];

const fail = (message: string): void => { errors.push(message); };
const warn = (message: string): void => { warnings.push(message); };
const isDirectory = (path: string): boolean => {
  try {
    return existsSync(path) && statSync(path).isDirectory();
  } catch {
    return false;
  }
};
const isFile = (path: string): boolean => {
  try {
    return existsSync(path) && statSync(path).isFile();
  } catch {
    return false;
  }
};
const repoPath = (value: string): string => join(root, value);
const relPath = (value: string): string => relative(root, value).split("\\").join("/");

if (!isFile(matrixPath)) {
  fail("missing docs/architecture/MODULE_MATRIX.json");
} else {
  let matrix: {
    schema_version: number;
    status_values: string[];
    test_status_values: string[];
    required_paths: string[];
    forbidden_implementation_paths: Array<{ path: string; replacement: string; compatibility_facade_allowed?: boolean }>;
    modules: ModuleRecord[];
  };

  try {
    matrix = JSON.parse(readFileSync(matrixPath, "utf8"));
  } catch (error) {
    fail(`invalid MODULE_MATRIX.json: ${error instanceof Error ? error.message : String(error)}`);
    matrix = {
      schema_version: 0,
      status_values: [],
      test_status_values: [],
      required_paths: [],
      forbidden_implementation_paths: [],
      modules: [],
    };
  }

  if (matrix.schema_version !== 1) fail("MODULE_MATRIX.json must use schema_version 1");
  if (!Array.isArray(matrix.modules) || matrix.modules.length === 0) fail("module matrix is empty");

  const ids = new Set<string>();
  const paths = new Set<string>();
  for (const module of matrix.modules ?? []) {
    if (!module.module_id || ids.has(module.module_id)) fail(`duplicate or empty module_id: ${module.module_id}`);
    if (!module.path || paths.has(module.path)) fail(`duplicate or empty module path: ${module.path}`);
    ids.add(module.module_id);
    paths.add(module.path);
    for (const field of ["responsibility", "implementation_status", "test_status"] as const) {
      if (!module[field]) fail(`${module.module_id}: missing ${field}`);
    }
    for (const field of ["public_api", "allowed_dependencies", "acceptance_criteria", "actual_evidence", "blockers"] as const) {
      if (!Array.isArray(module[field])) fail(`${module.module_id}: ${field} must be an array`);
    }
    if (!matrix.status_values.includes(module.implementation_status))
      fail(`${module.module_id}: invalid implementation_status ${module.implementation_status}`);
    if (!matrix.test_status_values.includes(module.test_status))
      fail(`${module.module_id}: invalid test_status ${module.test_status}`);
    for (const dependency of module.allowed_dependencies ?? []) {
      if (!ids.has(dependency) && !(matrix.modules ?? []).some(candidate => candidate.module_id === dependency))
        fail(`${module.module_id}: unknown allowed dependency ${dependency}`);
    }
  }

  for (const required of matrix.required_paths ?? []) {
    if (!isDirectory(repoPath(required))) fail(`required directory is missing: ${required}`);
    const owners = (matrix.modules ?? []).filter(module => module.path === required);
    if (owners.length !== 1) fail(`required path must have exactly one matrix owner: ${required}`);
  }

  for (const forbidden of matrix.forbidden_implementation_paths ?? []) {
    const forbiddenFile = repoPath(forbidden.path);
    const source = isFile(forbiddenFile) ? readFileSync(forbiddenFile, "utf8") : "";
    const isMarkedFacade = source.includes("Compatibility facade") && /@import\(\s*["']\.\.[^"']+["']\s*\)/.test(source);
    if (isFile(forbiddenFile) && !(forbidden.compatibility_facade_allowed && isMarkedFacade)) {
      fail(`forbidden monolithic implementation exists: ${forbidden.path} (move to ${forbidden.replacement})`);
    }
  }

  const moduleById = new Map((matrix.modules ?? []).map(module => [module.module_id, module]));
  const sourceModule = (file: string): string | null => {
    const relativeSource = relPath(file);
    if (relativeSource === "src/root.zig") return "public-api";
    if (!relativeSource.startsWith("src/")) return null;
    const relativeToSrc = relativeSource.slice("src/".length);
    if (["app.zig", "http.zig", "router.zig", "server.zig", "core/services.zig"].includes(relativeToSrc))
      return "legacy-monolith";
    const first = relativeToSrc.split("/")[0];
    return moduleById.has(first) ? first : null;
  };

  const sourceFiles: string[] = [];
  const walk = (directory: string): void => {
    if (!isDirectory(directory)) return;
    for (const entry of readdirSync(directory, { withFileTypes: true })) {
      if ([".git", ".zig-cache", "zig-out", "zig-pkg", "node_modules"].includes(entry.name)) continue;
      const child = join(directory, entry.name);
      if (entry.isDirectory()) walk(child);
      else if ([".zig", ".ts", ".js"].includes(extname(entry.name))) sourceFiles.push(child);
    }
  };
  for (const directory of ["src", "tools", "packages", "examples", "koko-app", "tests", "benchmarks", "scripts"]) walk(repoPath(directory));

  const resolveLocalImport = (from: string, specifier: string): string | null => {
    const looksLocal = specifier.startsWith(".") || /\.(zig|ts|js)$/.test(specifier);
    if (!looksLocal) return null;
    const base = resolve(dirname(from), specifier);
    const candidates = [
      base,
      `${base}.zig`,
      `${base}.ts`,
      `${base}.js`,
      join(base, "index.zig"),
      join(base, "index.ts"),
      join(base, "index.js"),
    ];
    return candidates.find(isFile) ?? null;
  };

  const imports = (file: string): string[] => {
    const source = readFileSync(file, "utf8");
    const specs = new Set<string>();
    for (const match of source.matchAll(/@import\(\s*["']([^"']+)["']\s*\)/g)) specs.add(match[1]);
    for (const match of source.matchAll(/(?:from|import\s*\(|require\s*\()\s*["']([^"']+)["']/g)) specs.add(match[1]);
    return [...specs];
  };

  const graph = new Map<string, Set<string>>();
  for (const file of sourceFiles) {
    const fromModule = sourceModule(file);
    if (relPath(file).startsWith("src/") && fromModule === null) fail(`source file is outside the module matrix: ${relPath(file)}`);
    const localEdges = new Set<string>();
    for (const specifier of imports(file)) {
      const target = resolveLocalImport(file, specifier);
      if (!target) {
        const looksLocal = specifier.startsWith(".") || /\.(zig|ts|js)$/.test(specifier);
        if (looksLocal) fail(`unresolved relative import in ${relPath(file)}: ${specifier}`);
        continue;
      }
      localEdges.add(target);
      const targetModule = sourceModule(target);
      if (!relPath(file).startsWith("src/") || fromModule === null || fromModule === "public-api" || fromModule === "legacy-monolith") continue;
      if (targetModule === null) {
        fail(`import target is outside the module matrix: ${relPath(file)} -> ${relPath(target)}`);
      } else if (targetModule === "legacy-monolith") {
        fail(`legacy monolith import: ${relPath(file)} -> ${relPath(target)}`);
      } else {
        const allowed = moduleById.get(fromModule)?.allowed_dependencies ?? [];
        if (targetModule !== fromModule && !allowed.includes(targetModule))
          fail(`disallowed dependency: ${fromModule} (${relPath(file)}) -> ${targetModule} (${relPath(target)})`);
      }
    }
    graph.set(file, localEdges);
  }

  const visiting = new Set<string>();
  const visited = new Set<string>();
  const reportedCycles = new Set<string>();
  const visit = (file: string, trail: string[]): void => {
    if (visiting.has(file)) {
      const start = trail.indexOf(file);
      const cycle = [...trail.slice(start), file].map(relPath).join(" -> ");
      if (!reportedCycles.has(cycle)) {
        reportedCycles.add(cycle);
        fail(`circular repository import: ${cycle}`);
      }
      return;
    }
    if (visited.has(file)) return;
    visiting.add(file);
    for (const target of graph.get(file) ?? []) visit(target, [...trail, file]);
    visiting.delete(file);
    visited.add(file);
  };
  for (const file of graph.keys()) visit(file, []);

  if (matrix.modules.some(module => module.implementation_status === "missing" && module.test_status === "verified"))
    warn("a missing implementation is marked verified; review matrix evidence");
}

const result = {
  status: errors.length === 0 ? "PASS" : "FAIL",
  error_count: errors.length,
  warning_count: warnings.length,
  errors,
  warnings,
};

if (jsonOutput) console.log(JSON.stringify(result, null, 2));
else {
  console.log(`Architecture governance: ${result.status}`);
  for (const error of errors) console.error(`ERROR: ${error}`);
  for (const warning of warnings) console.warn(`WARN: ${warning}`);
  console.log(`Checked ${result.error_count} error(s), ${result.warning_count} warning(s).`);
}
if (errors.length > 0) process.exitCode = 1;
