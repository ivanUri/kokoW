/** Generate deterministic KokoW HTTP adapters from versioned metadata. */
import { readFileSync, mkdirSync, writeFileSync } from "node:fs";
import { dirname, resolve } from "node:path";

type Field = { name: string; required: boolean; default_json?: string | null };
type Operation = {
  operation_id: string;
  idl_operation: string;
  method: string;
  path: string;
  request_type: string;
  response_type: string;
  success_status: string;
  error_status: string;
  encoding: string;
  request_fields: Field[];
};
type Mapping = {
  mapping_version: number;
  idl: { interface: string; operation?: string };
  operations: Operation[];
};

const methods = new Set(["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]);
const statuses = new Set(["ok", "created", "accepted", "no_content", "bad_request", "unauthorized", "forbidden", "not_found", "internal_server_error"]);
const identifier = /^[A-Za-z_][A-Za-z0-9_]*$/;

function fail(message: string): never {
  throw new Error(`http mapping: ${message}`);
}

function zigString(value: string): string {
  return `"${value.replaceAll("\\", "\\\\").replaceAll('"', '\\"').replaceAll("\r", "\\r").replaceAll("\n", "\\n").replaceAll("\t", "\\t")}"`;
}

function normalizedOperation(operation: Partial<Operation>, fallback: string | undefined): Operation {
  const idlOperation = operation.idl_operation ?? fallback;
  if (typeof idlOperation !== "string") fail(`missing idl_operation for ${operation.operation_id ?? "operation"}`);
  return { ...operation, idl_operation: idlOperation } as Operation;
}

function readMapping(path: string): Mapping {
  const value = JSON.parse(readFileSync(path, "utf8")) as Partial<Mapping>;
  if (value.mapping_version !== 1) fail("mapping_version must be 1");
  if (!value.idl || typeof value.idl.interface !== "string" || !identifier.test(value.idl.interface))
    fail("idl.interface must be a Zig identifier");
  if (!Array.isArray(value.operations) || value.operations.length === 0) fail("operations must be non-empty");

  const operations = value.operations.map(operation => normalizedOperation(operation, value.idl?.operation));
  const seen = new Set<string>();
  for (const operation of operations) {
    if (!identifier.test(operation.operation_id)) fail(`invalid operation_id: ${operation.operation_id}`);
    if (!identifier.test(operation.idl_operation)) fail(`invalid idl_operation: ${operation.idl_operation}`);
    if (!methods.has(operation.method)) fail(`unsupported method: ${operation.method}`);
    if (!operation.path.startsWith("/") || operation.path.includes("%")) fail(`invalid path: ${operation.path}`);
    for (const name of [operation.request_type, operation.response_type])
      if (!identifier.test(name)) fail(`invalid type name: ${name}`);
    if (!statuses.has(operation.success_status) || !statuses.has(operation.error_status))
      fail(`unsupported status mapping for ${operation.operation_id}`);
    if (operation.encoding !== "json") fail(`unsupported encoding: ${operation.encoding}`);
    if (!Array.isArray(operation.request_fields)) fail(`request_fields must be an array for ${operation.operation_id}`);
    const fieldNames = new Set<string>();
    for (const field of operation.request_fields) {
      if (!identifier.test(field.name)) fail(`invalid request field name: ${field.name}`);
      if (typeof field.required !== "boolean") fail(`request field required must be boolean: ${field.name}`);
      if (field.required && field.default_json != null) fail(`required field cannot have a default: ${field.name}`);
      if (field.default_json != null) {
        try { JSON.parse(field.default_json); } catch { fail(`default_json is not valid JSON: ${field.name}`); }
      }
      if (fieldNames.has(field.name)) fail(`duplicate request field: ${field.name}`);
      fieldNames.add(field.name);
    }
    if (seen.has(operation.operation_id)) fail(`duplicate operation_id: ${operation.operation_id}`);
    seen.add(operation.operation_id);
  }
  return { mapping_version: value.mapping_version, idl: value.idl, operations } as Mapping;
}

function renderFields(fields: Field[]): string {
  if (fields.length === 0) return "&.{}";
  return `&.{${fields.map(field => `.{ .name = ${zigString(field.name)}, .required = ${field.required}${field.default_json == null ? "" : `, .default_json = ${zigString(field.default_json)}`} }`).join(", ")}}`;
}

function renderAdapter(operation: Operation, index: number, interfaceName: string): string {
  return `pub fn endpoint_${operation.operation_id}(comptime native: contract.${interfaceName}.${operation.idl_operation}) type {
    return struct {
        pub fn handle(ctx: *w.Context) !w.Response {
            const parsed = w.contract.http.parseJson(
                ctx.allocator,
                contract.${operation.request_type},
                ctx.request.body,
                mapping.operations[${index}].request_fields,
            ) catch |err| return w.contract.http.errorResponse(ctx.allocator, err);
            defer parsed.deinit();
            const result: contract.${operation.response_type} = native(parsed.value);
            return (try w.Response.json(ctx.allocator, result)).withStatus(.${operation.success_status});
        }
    };
}

pub fn route_${operation.operation_id}(comptime native: contract.${interfaceName}.${operation.idl_operation}) w.Route {
    return .{
        .method = .${operation.method},
        .pattern = ${zigString(operation.path)},
        .handler = endpoint_${operation.operation_id}(native).handle,
        .operation_id = ${zigString(operation.operation_id)},
    };
}
`;
}

function render(mapping: Mapping): string {
  const template = readFileSync(new URL("../templates/http_adapter.zig.tmpl", import.meta.url), "utf8");
  const operationsMetadata = mapping.operations.map(operation => `.{
        .operation_id = ${zigString(operation.operation_id)},
        .idl_operation = ${zigString(operation.idl_operation)},
        .method = .${operation.method},
        .path = ${zigString(operation.path)},
        .success_status = .${operation.success_status},
        .error_status = .${operation.error_status},
        .request_type = ${zigString(operation.request_type)},
        .response_type = ${zigString(operation.response_type)},
        .request_fields = ${renderFields(operation.request_fields)},
    }`).join(",\n    ");
  const adapters = mapping.operations.map((operation, index) => renderAdapter(operation, index, mapping.idl.interface)).join("\n");
  const routeCalls = mapping.operations.map((operation, index) => `route_${operation.operation_id}(natives[${index}])`).join(",\n        ");
  const compatRoute = mapping.operations.length === 1 ? `pub fn route(comptime native: contract.${mapping.idl.interface}.${mapping.operations[0].idl_operation}) w.Route {
    return route_${mapping.operations[0].operation_id}(native);
}
` : "";
  const values: Record<string, string> = {
    MAPPING_VERSION: String(mapping.mapping_version),
    OPERATIONS_METADATA: operationsMetadata,
    ADAPTERS: adapters,
    OPERATION_COUNT: String(mapping.operations.length),
    ROUTE_CALLS: routeCalls,
    COMPAT_ROUTE: compatRoute,
  };
  return template.replace(/\{\{([A-Z_]+)\}\}/g, (_match, key: string) => values[key] ?? fail(`unknown template placeholder: ${key}`));
}

function main(): void {
  const inputIndex = process.argv.indexOf("--input");
  const outputIndex = process.argv.indexOf("--output");
  if (inputIndex < 0 || outputIndex < 0 || !process.argv[inputIndex + 1] || !process.argv[outputIndex + 1])
    fail("usage: --input mapping.json --output generated.zig");
  const output = resolve(process.argv[outputIndex + 1]);
  mkdirSync(dirname(output), { recursive: true });
  writeFileSync(output, render(readMapping(resolve(process.argv[inputIndex + 1]))), "utf8");
}

main();
