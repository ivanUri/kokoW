import { execFileSync } from "node:child_process";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "../..");
const zig = process.env.ZIG ?? "zig";
const cases = [
  ["unsafe_script.zig", "interpolation is forbidden in this HTML context"],
  ["unsafe_event.zig", "interpolation is forbidden in this HTML context"],
  ["unsafe_style.zig", "interpolation is forbidden in this HTML context"],
  ["url_composed.zig", "SafeUrl must occupy the complete URL attribute value"],
  ["unsupported_filter.zig", "template filters are not supported"],
  ["unquoted_attribute.zig", "interpolation is forbidden in this HTML context"],
  ["static_dynamic.zig", "StaticPage requires fully static HTML; interpolation is not allowed"],
  ["unknown_nested_field.zig", "template field does not exist"],
];

for (const [fixture, expected] of cases) {
  let failed = false;
  let output = "";
  try {
    execFileSync(zig, [
      "test",
      "--dep",
      "kokow",
      `-Mroot=${join(root, "tests", "compile_fail", fixture)}`,
      `-Mkokow=${join(root, "src", "root.zig")}`,
    ], { cwd: root, stdio: ["ignore", "pipe", "pipe"] });
  } catch (error) {
    failed = true;
    output = `${error.stdout ?? ""}${error.stderr ?? ""}`;
  }
  if (!failed) throw new Error(`${fixture} unexpectedly compiled`);
  if (!output.includes(expected)) throw new Error(`${fixture} did not report ${expected}:\n${output}`);
  if (!/template line \d+, column \d+/.test(output)) throw new Error(`${fixture} did not report source coordinates:\n${output}`);
}

console.log(`compile-fail templates: ${cases.length} passed`);
