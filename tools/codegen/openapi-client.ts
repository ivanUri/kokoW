/** Generate deterministic OpenAPI and TypeScript client artifacts. */
import { readFileSync, mkdirSync, writeFileSync } from "node:fs";
import { dirname, resolve } from "node:path";

type Field = { name: string; required: boolean; default_json?: string | null; schema_type?: string; nullable?: boolean };
type Operation = {
  operation_id: string;
  method: string;
  path: string;
  request_type: string;
  response_type: string;
  success_status: string;
  error_status: string;
  request_fields: Field[];
  response_fields: Field[];
  response_items_type?: string;
  additional_error_statuses?: string[];
  path_params?: string[];
  query_params?: string[];
  bearer_auth?: boolean;
  idempotency_key?: boolean;
};
type Mapping = { mapping_version: number; idl: { interface: string }; operations: Operation[] };
type Schema = { type: "object"; properties: Record<string, Record<string, unknown>>; required?: string[]; additionalProperties: false } | { type: "array"; items: { $ref: string } };

const identifiers = /^[A-Za-z_][A-Za-z0-9_]*$/;
const schemaTypes = new Set(["string", "number", "integer", "boolean", "object", "array"]);
const statusCodes: Record<string, number> = { ok: 200, created: 201, accepted: 202, no_content: 204, bad_request: 400, unauthorized: 401, forbidden: 403, not_found: 404, conflict: 409, too_many_requests: 429, internal_server_error: 500, service_unavailable: 503 };

function fail(message: string): never {
  throw new Error(`openapi/client: ${message}`);
}

function readMapping(path: string): Mapping {
  const mapping = JSON.parse(readFileSync(path, "utf8")) as Mapping;
  if (mapping.mapping_version !== 1 || !mapping.idl?.interface || !identifiers.test(mapping.idl.interface)) fail("unsupported mapping version or interface");
  if (!Array.isArray(mapping.operations) || mapping.operations.length === 0) fail("operations must be non-empty");
  const operations = new Set<string>();
  const routes = new Set<string>();
  for (const operation of mapping.operations) {
    if (!identifiers.test(operation.operation_id) || !identifiers.test(operation.request_type) || !identifiers.test(operation.response_type)) fail(`invalid identifiers for ${operation.operation_id}`);
    if (operations.has(operation.operation_id)) fail(`duplicate operation_id: ${operation.operation_id}`);
    operations.add(operation.operation_id);
    if (!["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"].includes(operation.method)) fail(`unsupported method: ${operation.method}`);
    if (!operation.path.startsWith("/") || operation.path.includes("%")) fail(`invalid path: ${operation.path}`);
    const route = operation.method + " " + openapiPath(operation.path);
    if (routes.has(route)) fail(`duplicate route: ${route}`);
    routes.add(route);
    if (!statusCodes[operation.success_status] || statusCodes[operation.success_status] >= 300 ||
        !statusCodes[operation.error_status] || statusCodes[operation.error_status] < 400) fail(`unsupported status for ${operation.operation_id}`);
    if (operation.idempotency_key !== undefined && typeof operation.idempotency_key !== "boolean") fail("idempotency_key must be boolean");
    if (operation.idempotency_key && (operation.method !== "POST" || !operation.bearer_auth)) fail("idempotency_key requires an authenticated POST");
    if (operation.bearer_auth !== undefined && typeof operation.bearer_auth !== "boolean") fail("bearer_auth must be boolean");
    if (operation.additional_error_statuses !== undefined && !Array.isArray(operation.additional_error_statuses))
      fail("additional_error_statuses must be an array");
    for (const status of operation.additional_error_statuses ?? [])
      if (!statusCodes[status] || statusCodes[status] < 400) fail(`invalid additional error status: ${status}`);
    if (operation.response_items_type !== undefined && (!identifiers.test(operation.response_items_type) || operation.response_items_type === operation.response_type || !Array.isArray(operation.response_fields) || operation.response_fields.length !== 0))
      fail(`invalid array response: ${operation.operation_id}`);
    const pathParams = operation.path.split("/").filter(segment => /^[:*][A-Za-z_][A-Za-z0-9_]*$/.test(segment)).map(segment => segment.slice(1));
    const declaredPathParams = operation.path_params ?? [];
    if (new Set(pathParams).size !== declaredPathParams.length || pathParams.some(name => !declaredPathParams.includes(name))) fail(`path_params do not match ${operation.path}`);
    if ((operation.method === "GET" || operation.method === "HEAD") && operation.request_fields.length !== 0) fail(`${operation.method} operation cannot declare a JSON request body: ${operation.operation_id}`);
    for (const fields of [operation.request_fields, operation.response_fields]) {
      if (!Array.isArray(fields)) fail(`field schema missing for ${operation.operation_id}`);
      for (const field of fields) {
        if (!identifiers.test(field.name) || (field.schema_type && !schemaTypes.has(field.schema_type))) fail(`invalid field schema ${field.name}`);
        if (field.default_json != null) {
          try { JSON.parse(field.default_json); } catch { fail(`invalid default_json for ${field.name}`); }
        }
      }
    }
  }
  return mapping;
}

function fieldSchema(field: Field): Record<string, unknown> {
  const baseType = field.schema_type ?? "string";
  const schema: Record<string, unknown> = { type: field.nullable ? [baseType, "null"] : baseType };
  if (field.default_json != null) schema.default = JSON.parse(field.default_json);
  return schema;
}

function objectSchema(fields: Field[]): Schema {
  const properties: Record<string, Record<string, unknown>> = {};
  const required: string[] = [];
  for (const field of fields) {
    properties[field.name] = fieldSchema(field);
    if (field.required) required.push(field.name);
  }
  return { type: "object", properties, ...(required.length === 0 ? {} : { required }), additionalProperties: false };
}

function schemas(mapping: Mapping): Record<string, Schema> {
  const result: Record<string, Schema> = {};
  for (const operation of mapping.operations) {
    for (const [name, fields, items] of [[operation.request_type, operation.request_fields, undefined], [operation.response_type, operation.response_fields, operation.response_items_type]] as const) {
      const schema: Schema = items ? { type: "array", items: { $ref: `#/components/schemas/${items}` } } : objectSchema(fields);
      const previous = result[name];
      if (previous && JSON.stringify(previous) !== JSON.stringify(schema)) fail(`conflicting schema for ${name}`);
      result[name] = schema;
    }
  }
  for (const operation of mapping.operations)
    if (operation.response_items_type && result[operation.response_items_type]?.type !== "object")
      fail(`unknown array item schema: ${operation.response_items_type}`);
  return result;
}

function openapiPath(path: string): string {
  return path.split("/").map(segment => /^[:*][A-Za-z_][A-Za-z0-9_]*$/.test(segment) ? `{${segment.slice(1)}}` : segment).join("/");
}

function openapi(mapping: Mapping): string {
  const paths: Record<string, Record<string, unknown>> = Object.create(null);
  for (const operation of mapping.operations) {
    const hasBody = operation.method !== "GET" && operation.method !== "HEAD" && operation.request_fields.length !== 0;
    const parameters: Array<{ name: string; in: string; required: boolean; schema: Record<string, unknown> }> = [
      ...(operation.path_params ?? []).map(name => ({ name, in: "path", required: true, schema: { type: "string" } })),
      ...(operation.query_params ?? []).map(name => ({ name, in: "query", required: false, schema: { type: "string" } })),
    ];
    if (operation.idempotency_key) parameters.push({
      name: "Idempotency-Key", in: "header", required: true,
      schema: { type: "string", minLength: 1, maxLength: 128, pattern: "^[A-Za-z0-9._~-]+$" },
    });
    const path = openapiPath(operation.path);
    const entry = paths[path] ??= Object.create(null);
    entry[operation.method.toLowerCase()] = {
        operationId: operation.operation_id,
        ...(operation.bearer_auth ? { security: [{ bearerAuth: [] }] } : {}),
        ...(parameters.length === 0 ? {} : { parameters }),
        ...(hasBody ? { requestBody: { required: operation.request_fields.some(field => field.required), content: { "application/json": { schema: { $ref: `#/components/schemas/${operation.request_type}` } } } } } : {}),
        responses: {
          [String(statusCodes[operation.success_status])]: operation.success_status === "no_content" || operation.method === "HEAD" ? { description: "Successful response" } : { description: "Successful response", content: { "application/json": { schema: { $ref: `#/components/schemas/${operation.response_type}` } } } },
          ...Object.fromEntries([operation.error_status, ...(operation.additional_error_statuses ?? [])].map(status => [String(statusCodes[status]), { description: "Request error", ...(status === "too_many_requests"
            ? { headers: { "Retry-After": { schema: { type: "integer", minimum: 1 } } } } : {}), content: { "application/json": { schema: { $ref: "#/components/schemas/ErrorEnvelope" } } } }])),
        },
    };
  }
  return JSON.stringify({
    openapi: "3.1.0",
    info: { title: `${mapping.idl.interface} API`, version: `mapping-${mapping.mapping_version}` },
    paths,
    components: { ...(mapping.operations.some(operation => operation.bearer_auth) ? { securitySchemes: { bearerAuth: { type: "http", scheme: "bearer" } } } : {}), schemas: { ...schemas(mapping), ErrorEnvelope: { type: "object", properties: { error: { type: "object", properties: { code: { type: "string" }, message: { type: "string" } }, required: ["code", "message"], additionalProperties: false } }, required: ["error"], additionalProperties: false } } },
  }, null, 2) + "\n";
}

function tsType(field: Field): string {
  const base = field.schema_type === "number" || field.schema_type === "integer" ? "number" : field.schema_type === "boolean" ? "boolean" : field.schema_type === "object" ? "Record<string, unknown>" : field.schema_type === "array" ? "unknown[]" : "string";
  return field.nullable ? `${base} | null` : base;
}

function tsFields(fields: Field[]): string {
  return fields.map(field => `  ${field.name}${field.required ? "" : "?"}: ${tsType(field)};`).join("\n");
}

function client(mapping: Mapping): string {
  const types = new Map<string, Field[]>();
  const arrayTypes = new Map<string, string>();
  for (const operation of mapping.operations) {
    types.set(operation.request_type, operation.request_fields);
    if (operation.response_items_type) arrayTypes.set(operation.response_type, operation.response_items_type);
    else types.set(operation.response_type, operation.response_fields);
  }
  const declarations = [...types.entries()].map(([name, fields]) => `export interface ${name} {\n${tsFields(fields)}\n}`).concat([...arrayTypes.entries()].map(([name, item]) => `export type ${name} = ${item}[];`)).join("\n\n");
  const usesIdempotency = mapping.operations.some(operation => operation.idempotency_key);
  const usesBearer = mapping.operations.some(operation => operation.bearer_auth);
  const methods = mapping.operations.map(operation => {
    const pathParams = operation.path_params ?? [];
    const queryParams = operation.query_params ?? [];
    const hasBody = operation.method !== "GET" && operation.method !== "HEAD" && operation.request_fields.length !== 0;
    const returnType = operation.success_status === "no_content" || operation.method === "HEAD" ? "void" : operation.response_type;
    const argumentsList = [
      ...pathParams.map(name => `${name}: string`),
      ...(hasBody ? [`input: ${operation.request_type}`] : []),
      ...(queryParams.length === 0 ? [] : [`query: { ${queryParams.map(name => `${name}?: string`).join("; ")} } = {}`]),
      ...(operation.idempotency_key ? ["idempotencyKey = globalThis.crypto.randomUUID()"] : []),
    ].join(", ");
    const pathExpressionBase = operation.path.split("/").map(segment => {
      const name = segment.slice(1);
      return (segment.startsWith(":") || segment.startsWith("*")) && pathParams.includes(name)
        ? (segment.startsWith("*") ? `${name}.split("/").map(encodeURIComponent).join("/")` : `encodeURIComponent(${name})`)
        : JSON.stringify(segment);
    }).join(' + "/" + ');
    const query = queryParams.length === 0 ? "" : ` + (() => { const params = new URLSearchParams(); ${queryParams.map(name => `if (query.${name} !== undefined) params.set("${name}", query.${name});`).join(" ")} const encoded = params.toString(); return encoded ? "?" + encoded : ""; })()`;
    const pathExpression = `(${pathExpressionBase})${query}`;
    const input = hasBody ? ", input" : operation.bearer_auth ? ", undefined" : "";
    const auth = operation.bearer_auth ? ", true" : "";
    const key = operation.idempotency_key ? ", idempotencyKey" : "";
    return `  async ${operation.operation_id}(${argumentsList}): Promise<${returnType}> {
    return this.request<${returnType}>(${pathExpression}, "${operation.method}"${input}${auth}${key});
  }`;
  }).join("\n\n");
  const className = `${mapping.idl.interface}Client`;
  return `/** Generated by tools/codegen/openapi-client.ts. DO NOT EDIT. */
${declarations}

export interface StructuredError { error: { code: string; message: string } }

export class KokoWApiError extends Error {
  readonly status: number;
  readonly body: StructuredError;

  constructor(status: number, body: StructuredError) {
    super(body.error.message);
    this.status = status;
    this.body = body;
    this.name = "KokoWApiError";
  }
}

export interface ${className}Options {
  baseUrl: string;
  fetch?: typeof fetch;${usesBearer ? "\n  bearerToken?: string | (() => string);" : ""}
}

export class ${className} {
  private readonly baseUrl: string;
  private readonly fetchImpl: typeof fetch;${usesBearer ? "\n  private readonly bearerToken: " + className + "Options[\"bearerToken\"];" : ""}

  constructor(options: ${className}Options) {
    this.baseUrl = options.baseUrl.replace(/\\/$/, "");
    this.fetchImpl = options.fetch ?? globalThis.fetch.bind(globalThis);${usesBearer ? "\n    this.bearerToken = options.bearerToken;" : ""}
    if (!this.fetchImpl) throw new Error("A fetch implementation is required");
  }

${methods}

  private async request<T>(path: string, method: string, input?: unknown${usesBearer ? ", authenticated = false" : ""}${usesIdempotency ? ", idempotencyKey?: string" : ""}): Promise<T> {
    const init: RequestInit = {
      method,
      headers: { "content-type": "application/json" },
    };
    if (input !== undefined) init.body = JSON.stringify(input);
${usesBearer ? `    if (authenticated) {
      const token = typeof this.bearerToken === "function" ? this.bearerToken() : this.bearerToken;
      if (token) init.headers = { ...init.headers, authorization: "Bearer " + token };
      init.redirect = "error";
    }
` : ""}${usesIdempotency ? `    if (idempotencyKey !== undefined) init.headers = { ...init.headers, "idempotency-key": idempotencyKey };
` : ""}    const response = await this.fetchImpl(this.baseUrl + path, init);
    if (!response.ok) {
      let body: StructuredError = { error: { code: "http_error", message: "HTTP " + response.status } };
      if (method !== "HEAD") {
        try {
          const candidate = await response.json() as Partial<StructuredError>;
          if (typeof candidate?.error?.code === "string" && typeof candidate.error.message === "string")
            body = candidate as StructuredError;
        } catch { /* Error responses need not have a JSON body. */ }
      }
      throw new KokoWApiError(response.status, body);
    }
    if (method === "HEAD" || response.status === 204 || response.status === 205) return undefined as T;
    return await response.json() as T;
  }
}
`;
}

function main(): void {
  const inputIndex = process.argv.indexOf("--input");
  const openapiIndex = process.argv.indexOf("--openapi");
  const clientIndex = process.argv.indexOf("--client");
  if (inputIndex < 0 || openapiIndex < 0 || clientIndex < 0) fail("usage: --input mapping.json --openapi openapi.json --client client.ts");
  const mapping = readMapping(resolve(process.argv[inputIndex + 1]));
  const outputs = [[process.argv[openapiIndex + 1], openapi(mapping)], [process.argv[clientIndex + 1], client(mapping)]] as const;
  for (const [path, content] of outputs) {
    const output = resolve(path);
    mkdirSync(dirname(output), { recursive: true });
    writeFileSync(output, content, "utf8");
  }
}

main();
