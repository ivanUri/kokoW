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
  contextual?: boolean;
  request_fields: Field[];
  path_params?: string[];
  query_params?: string[];
  /** Maps transport values into fields on the native request type. */
  native_input_fields?: Record<string, string>;
};
type Mapping = {
  mapping_version: number;
  idl: { interface: string; operation?: string };
  operations: Operation[];
};

const methods = new Set(["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]);
const statuses = new Set(["ok", "created", "accepted", "no_content", "bad_request", "unauthorized", "forbidden", "not_found", "internal_server_error", "service_unavailable"]);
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
  const routes = new Set<string>();
  for (const operation of operations) {
    if (!identifier.test(operation.operation_id)) fail(`invalid operation_id: ${operation.operation_id}`);
    if (!identifier.test(operation.idl_operation)) fail(`invalid idl_operation: ${operation.idl_operation}`);
    if (!methods.has(operation.method)) fail(`unsupported method: ${operation.method}`);
    if (!operation.path.startsWith("/") || operation.path.includes("%")) fail(`invalid path: ${operation.path}`);
    for (const name of [operation.request_type, operation.response_type])
      if (!identifier.test(name)) fail(`invalid type name: ${name}`);
    if (!statuses.has(operation.success_status) || !statuses.has(operation.error_status))
      fail(`unsupported status mapping for ${operation.operation_id}`);
    if (operation.contextual !== undefined && typeof operation.contextual !== "boolean") fail("contextual must be a boolean");
    if (operation.encoding !== "json") fail(`unsupported encoding: ${operation.encoding}`);
    if (!Array.isArray(operation.request_fields)) fail(`request_fields must be an array for ${operation.operation_id}`);
    const pathParams = operation.path.split("/").filter(segment => /^[:*][A-Za-z_][A-Za-z0-9_]*$/.test(segment)).map(segment => segment.slice(1));
    const declaredPathParams = operation.path_params ?? [];
    if (new Set(pathParams).size !== declaredPathParams.length || pathParams.some(name => !declaredPathParams.includes(name)))
      fail(`path_params do not match ${operation.path}`);
    if ((operation.method === "GET" || operation.method === "HEAD") && operation.request_fields.length !== 0)
      fail(`${operation.method} operation cannot declare a JSON request body: ${operation.operation_id}`);
    for (const name of [...declaredPathParams, ...(operation.query_params ?? [])])
      if (!identifier.test(name)) fail(`invalid transport parameter: ${name}`);
    const transportParams = [...declaredPathParams, ...(operation.query_params ?? [])];
    if (new Set(transportParams).size !== transportParams.length) fail("duplicate transport parameter");
    const nativeNames = new Set<string>();
    for (const name of transportParams) {
      const nativeField = operation.native_input_fields?.[name];
      if (!nativeField || !identifier.test(nativeField))
        fail(`native_input_fields must map transport parameter ${name} to a native field`);
      if (nativeNames.has(nativeField)) fail(`duplicate native transport field: ${nativeField}`);
      nativeNames.add(nativeField);
    }
    const fieldNames = new Set<string>();
    for (const field of operation.request_fields) {
      if (!identifier.test(field.name)) fail(`invalid request field name: ${field.name}`);
      if (typeof field.required !== "boolean") fail(`request field required must be boolean: ${field.name}`);
      if (field.required && field.default_json != null) fail(`required field cannot have a default: ${field.name}`);
      if (field.default_json != null) {
        try { JSON.parse(field.default_json); } catch { fail(`default_json is not valid JSON: ${field.name}`); }
      }
      if (fieldNames.has(field.name)) fail(`duplicate request field: ${field.name}`);
      if (nativeNames.has(field.name)) fail(`body field overlaps transport field: ${field.name}`);
      fieldNames.add(field.name);
    }
    if (seen.has(operation.operation_id)) fail(`duplicate operation_id: ${operation.operation_id}`);
    seen.add(operation.operation_id);
    const route = operation.method + " " + operation.path;
    if (routes.has(route)) fail(`duplicate route: ${route}`);
    routes.add(route);
  }
  return { mapping_version: value.mapping_version, idl: value.idl, operations } as Mapping;
}

function renderFields(fields: Field[]): string {
  if (fields.length === 0) return "&.{}";
  return `&.{${fields.map(field => `.{ .name = ${zigString(field.name)}, .required = ${field.required}${field.default_json == null ? "" : `, .default_json = ${zigString(field.default_json)}`} }`).join(", ")}}`;
}

function renderNames(names: string[]): string {
  if (names.length === 0) return "&.{}";
  return `&.{${names.map(name => zigString(name)).join(", ")}}`;
}

function renderTransportInput(operation: Operation): string {
  const nativeFields = operation.native_input_fields ?? {};
  return [...(operation.path_params ?? []).map(name => ({ name, source: `ctx.param(${zigString(name)})`, required: true })),
    ...(operation.query_params ?? []).map(name => ({ name, source: `ctx.query(${zigString(name)})`, required: false }))]
    .map(value => `                .{ .name = ${zigString(nativeFields[value.name])}, .value = ${value.source}, .required = ${value.required} },`)
    .join("\n");
}

function renderAdapter(operation: Operation, index: number, interfaceName: string): string {
  const noBody = operation.method === "GET" || operation.method === "HEAD" || operation.request_fields.length === 0;
  const transport = renderTransportInput(operation);
  const nativeArgs = operation.contextual ? "comptime native: anytype, comptime on_error: anytype" : `comptime native: contract.${interfaceName}.${operation.idl_operation}`;
  const errorArg = operation.contextual ? ", on_error" : "";
  const invoke = (value: string) => operation.contextual ? `native(ctx, ${value}) catch |err| return on_error(ctx, err)` : `native(${value})`;
  const input = noBody && !transport ? `            const input: contract.${operation.request_type} = .{};
            const result: contract.${operation.response_type} = ${invoke("input")};` : `            const parsed = w.contract.http.${transport ? "parseJsonWithTransport" : "parseJson"}(
                ctx.allocator,
                contract.${operation.request_type},
                ${noBody ? '"{}"' : 'ctx.request.body'},
                mapping.operations[${index}].request_fields,${transport ? `\n                &.{\n${transport}\n                },` : ""}
            ) catch |err| return w.contract.http.errorResponse(ctx.allocator, err);
            defer parsed.deinit();
            const result: contract.${operation.response_type} = ${invoke("parsed.value")};`;
  const response = operation.success_status === "no_content" ? "            return .{ .status = .no_content };" : `            return (try w.Response.json(ctx.allocator, result)).withStatus(.${operation.success_status});`;
  const signatureCheck = operation.contextual ? `    // The contextual handler still implements the pinned IDL operation types.
    const signature = @typeInfo(@typeInfo(contract.${interfaceName}.${operation.idl_operation}).pointer.child).@"fn";
    if (signature.param_types.len != 1) @compileError("HTTP operation must have exactly one input");
    const input_type = signature.param_types[0] orelse @compileError("IDL operation must have a concrete input");
    if (input_type != contract.${operation.request_type} and input_type != ?contract.${operation.request_type})
        @compileError("Mapping request type does not match IDL operation");
    if (signature.return_type != contract.${operation.response_type})
        @compileError("Mapping response type does not match IDL operation");
` : "";
  return `pub fn endpoint_${operation.operation_id}(${nativeArgs}) type {
${signatureCheck}    return struct {
        pub fn handle(ctx: *w.Context) !w.Response {
${noBody && !transport && !operation.contextual && operation.success_status === "no_content" ? "            _ = ctx;\n" : ""}${input}
${operation.success_status === "no_content" ? "            _ = result;\n" : ""}${response}
        }
    };
}

pub fn route_${operation.operation_id}(${nativeArgs}) w.Route {
    return .{
        .method = .${operation.method},
        .pattern = ${zigString(operation.path)},
        .handler = endpoint_${operation.operation_id}(native${errorArg}).handle,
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
        .path_params = ${renderNames(operation.path_params ?? [])},
        .query_params = ${renderNames(operation.query_params ?? [])},
    }`).join(",\n    ");
  const adapters = mapping.operations.map((operation, index) => renderAdapter(operation, index, mapping.idl.interface)).join("\n");
  const routeCalls = mapping.operations.map((operation, index) => `route_${operation.operation_id}(natives[${index}]${operation.contextual ? ", on_error" : ""})`).join(",\n        ");
  const single = mapping.operations[0];
  const compatRoute = mapping.operations.length === 1 ? `pub fn route(${single.contextual ? "comptime native: anytype, comptime on_error: anytype" : `comptime native: contract.${mapping.idl.interface}.${single.idl_operation}`}) w.Route {
    return route_${single.operation_id}(native${single.contextual ? ", on_error" : ""});
}
` : "";
  const values: Record<string, string> = {
    MAPPING_VERSION: String(mapping.mapping_version),
    OPERATIONS_METADATA: operationsMetadata,
    ADAPTERS: adapters,
    OPERATION_COUNT: String(mapping.operations.length),
    ROUTE_CALLS: routeCalls,
    ROUTES_ARGS: mapping.operations.some(operation => operation.contextual) ? "comptime natives: anytype, comptime on_error: anytype" : "comptime natives: anytype",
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
  const source = render(readMapping(resolve(process.argv[inputIndex + 1])));
  writeFileSync(output, source.replaceAll("\r\n", "\n").trimEnd() + "\n", "utf8");
}

main();
