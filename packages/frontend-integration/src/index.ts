export type FetchLike = typeof fetch;

export type JsonClientOptions = {
  baseUrl: string;
  fetch?: FetchLike;
};

export class FrontendHttpError<T = unknown> extends Error {
  readonly status: number;
  readonly body: T;

  constructor(status: number, body: T) {
    super(`KokoW request failed with status ${status}`);
    this.status = status;
    this.body = body;
    this.name = "FrontendHttpError";
  }
}

/** Small framework-agnostic transport used by generated clients and UI code. */
export class JsonClient {
  private readonly baseUrl: string;
  private readonly fetchImpl: FetchLike;

  constructor(options: JsonClientOptions) {
    this.baseUrl = options.baseUrl.replace(/\/$/, "");
    this.fetchImpl = options.fetch ?? globalThis.fetch;
    if (!this.fetchImpl) throw new Error("A fetch implementation is required");
  }

  async request<TResponse, TBody = never>(path: string, init: { method?: string; body?: TBody; signal?: AbortSignal } = {}): Promise<TResponse> {
    const response = await this.fetchImpl(this.baseUrl + path, {
      method: init.method ?? "GET",
      headers: init.body === undefined ? undefined : { "content-type": "application/json" },
      body: init.body === undefined ? undefined : JSON.stringify(init.body),
      signal: init.signal,
    });
    if (response.status === 204 || response.status === 205 || response.status === 304 || init.method === "HEAD")
      return undefined as TResponse;
    const body = await response.json() as TResponse;
    if (!response.ok) throw new FrontendHttpError(response.status, body);
    return body;
  }
}
