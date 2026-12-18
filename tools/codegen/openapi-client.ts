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
};
type Mapping = { mapping_version: number; idl: { interface: string }; operations: Operation[] };
type Schema = { type: "object"; properties: Record<string, Record<string, unknown>>; required?: string[]; additionalProperties: false };

const identifiers = /^[A-Za-z_][A-Za-z0-9_]*$/;
const schemaTypes = new Set(["string", "number", "integer", "boolean", "object", "array"]);
const statusCodes: Record<string, number> = { ok: 200, created: 201, accepted: 202, no_content: 204, bad_request: 400, unauthorized: 401, forbidden: 403, not_found: 404, internal_server_error: 500 };

function fail(message: string): never {
  throw new Error(`openapi/client: ${message}`);
}

function readMapping(path: string): Mapping {
  const mapping = JSON.parse(readFileSync(path, "utf8")) as Mapping;
  if (mapping.mapping_version !== 1 || !mapping.idl?.interface || !identifiers.test(mapping.idl.interface)) fail("unsupported mapping version or interface");
  if (!Array.isArray(mapping.operations) || mapping.operations.length === 0) fail("operations must be non-empty");
  for (const operation of mapping.operations) {
    if (!identifiers.test(operation.operation_id) || !identifiers.test(operation.request_type) || !identifiers.test(operation.response_type)) fail(`invalid identifiers for ${operation.operation_id}`);
    if (!statusCodes[operation.success_status] || !statusCodes[operation.error_status]) fail(`unsupported status for ${operation.operation_id}`);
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
    for (const [name, fields] of [[operation.request_type, operation.request_fields], [operation.response_type, operation.response_fields]] as const) {
      const schema = objectSchema(fields);
      const previous = result[name];
      if (previous && JSON.stringify(previous) !== JSON.stringify(schema)) fail(`conflicting schema for ${name}`);
      result[name] = schema;
    }
  }
  return result;
}

function openapi(mapping: Mapping): string {
  const paths: Record<string, unknown> = {};
  for (const operation of mapping.operations) {
    paths[operation.path] = {
      [operation.method.toLowerCase()]: {
        operationId: operation.operation_id,
        requestBody: { required: operation.request_fields.some(field => field.required), content: { "application/json": { schema: { $ref: `#/components/schemas/${operation.request_type}` } } } },
        responses: {
          [String(statusCodes[operation.success_status])]: { description: "Successful response", content: { "application/json": { schema: { $ref: `#/components/schemas/${operation.response_type}` } } } },
          [String(statusCodes[operation.error_status])]: { description: "Request error", content: { "application/json": { schema: { $ref: "#/components/schemas/ErrorEnvelope" } } } },
        },
      },
    };
  }
  return JSON.stringify({
    openapi: "3.1.0",
    info: { title: `${mapping.idl.interface} API`, version: `mapping-${mapping.mapping_version}` },
    paths,
    components: { schemas: { ...schemas(mapping), ErrorEnvelope: { type: "object", properties: { error: { type: "object", properties: { code: { type: "string" }, message: { type: "string" } }, required: ["code", "message"], additionalProperties: false } }, required: ["error"], additionalProperties: false } } },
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
  for (const operation of mapping.operations) {
    types.set(operation.request_type, operation.request_fields);
    types.set(operation.response_type, operation.response_fields);
  }
  const declarations = [...types.entries()].map(([name, fields]) => `export interface ${name} {\n${tsFields(fields)}\n}`).join("\n\n");
  const methods = mapping.operations.map(operation => `  async ${operation.operation_id}(input: ${operation.request_type}): Promise<${operation.response_type}> {
    return this.request<${operation.response_type}>("${operation.path}", "${operation.method}", input);
  }`).join("\n\n");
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
  fetch?: typeof fetch;
}

export class ${className} {
  private readonly baseUrl: string;
  private readonly fetchImpl: typeof fetch;

  constructor(options: ${className}Options) {
    this.baseUrl = options.baseUrl.replace(/\\/$/, "");
    this.fetchImpl = options.fetch ?? globalThis.fetch;
    if (!this.fetchImpl) throw new Error("A fetch implementation is required");
  }

${methods}

  private async request<T>(path: string, method: string, input: unknown): Promise<T> {
    const response = await this.fetchImpl(this.baseUrl + path, {
      method,
      headers: { "content-type": "application/json" },
      body: JSON.stringify(input),
    });
    const body = await response.json() as T | StructuredError;
    if (!response.ok) throw new KokoWApiError(response.status, body as StructuredError);
    return body as T;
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
