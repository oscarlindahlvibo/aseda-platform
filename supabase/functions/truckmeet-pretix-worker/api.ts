import { bytes } from "../_shared/http.ts";
export class WorkerError extends Error {
  constructor(
    readonly code: string,
    readonly retrySeconds?: number,
    readonly permanent = false,
  ) {
    super(code);
  }
}
export function retryAfter(value: string | null, now = Date.now()): number {
  const seconds = value && /^\d+$/.test(value)
    ? Number(value)
    : value
    ? (Date.parse(value) - now) / 1000
    : 60;
  return Math.min(
    21600,
    Math.max(1, Number.isFinite(seconds) ? Math.ceil(seconds) : 60),
  );
}
export type Row = Record<string, unknown>;
export type Page = { results: Row[]; next: string | null };
export class PretixApi {
  readonly root: URL;
  constructor(
    base: string,
    organizer: string,
    event: string,
    readonly token: string,
    allowedBases: string[],
    readonly budget: (pause?: number) => Promise<number>,
    readonly transport: typeof fetch = fetch,
    readonly deadline = Date.now() + 45000,
  ) {
    const baseUrl = new URL(base.endsWith("/") ? base : base + "/");
    if (
      baseUrl.protocol !== "https:" || baseUrl.username || baseUrl.password ||
      baseUrl.search || baseUrl.hash || !allowedBases.includes(baseUrl.href) ||
      !/^[\w-]{1,120}$/.test(organizer) || !/^[\w-]{1,120}$/.test(event) ||
      !token
    ) throw new WorkerError("invalid_configuration", undefined, true);
    this.root = new URL(
      `api/v1/organizers/${organizer}/events/${event}/`,
      baseUrl,
    );
  }
  resolve(path: string): URL {
    const url = new URL(path, this.root);
    if (
      url.origin !== this.root.origin ||
      !url.pathname.startsWith(this.root.pathname) || url.username ||
      url.password || url.hash
    ) throw new WorkerError("unsafe_pagination", undefined, true);
    return url;
  }
  async get(path: string): Promise<Row> {
    const url = this.resolve(path);
    if (Date.now() > this.deadline) throw new WorkerError("time_budget");
    const wait = await this.budget();
    if (wait > 0) throw new WorkerError("rate_budget", Math.ceil(wait));
    const response = await this.transport(url, {
      headers: {
        Authorization: `Token ${this.token}`,
        Accept: "application/json",
      },
      redirect: "error",
      signal: AbortSignal.timeout(10000),
    });
    if (response.status === 429) {
      const seconds = retryAfter(response.headers.get("retry-after"));
      await this.budget(seconds);
      throw new WorkerError("pretix_rate_limited", seconds);
    }
    if (!response.ok) {
      throw new WorkerError(
        `pretix_${response.status}`,
        undefined,
        [400, 401, 403].includes(response.status),
      );
    }
    const result: unknown = JSON.parse(
      new TextDecoder().decode(await bytes(response, 8 * 1024 * 1024)),
    );
    if (!result || typeof result !== "object" || Array.isArray(result)) {
      throw new WorkerError("invalid_response");
    }
    return result as Row;
  }
  async page(path: string): Promise<Page> {
    const data = await this.get(path);
    if (
      !Array.isArray(data.results) ||
      !data.results.every((v) =>
        v && typeof v === "object" && !Array.isArray(v)
      ) || !(data.next === null || typeof data.next === "string")
    ) throw new WorkerError("invalid_page");
    if (data.next) this.resolve(data.next);
    return data as unknown as Page;
  }
  async all(path: string): Promise<Row[]> {
    const rows: Row[] = [], seen = new Set<string>();
    let next: string | null = path;
    while (next) {
      const url = this.resolve(next).href;
      if (seen.has(url) || seen.size >= 100 || rows.length > 20000) {
        throw new WorkerError("pagination_limit");
      }
      seen.add(url);
      const page = await this.page(next);
      rows.push(...page.results);
      next = page.next;
    }
    return rows;
  }
}
