// Ingen klient-SDK eller automatisk sessionlagring i tjänsteprocessen.
export class Supabase {
  constructor(
    readonly url: string,
    readonly key: string,
    readonly transport: typeof fetch = fetch,
  ) {}
  async request<T>(
    path: string,
    init: RequestInit = {},
    schema = "core",
    bearer = this.key,
  ): Promise<T> {
    const response = await this.transport(new URL(path, this.url), {
      ...init,
      headers: {
        apikey: this.key,
        Authorization: `Bearer ${bearer}`,
        "Content-Type": "application/json",
        "Accept-Profile": schema,
        "Content-Profile": schema,
        ...init.headers,
      },
      redirect: "error",
      signal: AbortSignal.timeout(15000),
    });
    if (!response.ok) throw new Error(`supabase_${response.status}`);
    if (
      response.status === 204 || response.headers.get("content-length") === "0"
    ) return undefined as T;
    const text = await response.text();
    return (text ? JSON.parse(text) : undefined) as T;
  }
  rpc<T>(
    schema: string,
    name: string,
    args: Record<string, unknown> = {},
    bearer = this.key,
  ): Promise<T> {
    return this.request(
      `/rest/v1/rpc/${name}`,
      { method: "POST", body: JSON.stringify(args) },
      schema,
      bearer,
    );
  }
  select<T>(schema: string, table: string, query: string): Promise<T[]> {
    return this.request(`/rest/v1/${table}?${query}`, {}, schema);
  }
}
