export const uuid =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export async function bytes(
  request: Request | Response,
  limit: number,
): Promise<Uint8Array<ArrayBuffer>> {
  if (Number(request.headers.get("content-length")) > limit) {
    throw new Error("body_limit");
  }
  const reader = request.body?.getReader();
  if (!reader) throw new Error("empty_body");
  const parts: Uint8Array[] = [];
  let length = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      length += value.length;
      if (length > limit) {
        await reader.cancel();
        throw new Error("body_limit");
      }
      parts.push(value);
    }
  } finally {
    reader.releaseLock();
  }
  const result = new Uint8Array(length);
  let offset = 0;
  for (const part of parts) {
    result.set(part, offset);
    offset += part.length;
  }
  return result;
}

export async function jsonBody(
  request: Request,
  limit = 4096,
): Promise<Record<string, unknown>> {
  const result: unknown = JSON.parse(
    new TextDecoder("utf-8", { fatal: true }).decode(
      await bytes(request, limit),
    ),
  );
  if (!result || typeof result !== "object" || Array.isArray(result)) {
    throw new Error("invalid_body");
  }
  return result as Record<string, unknown>;
}

export async function sha256(
  value: string | Uint8Array<ArrayBuffer>,
): Promise<string> {
  const data = typeof value === "string"
    ? new TextEncoder().encode(value)
    : value;
  return Array.from(
    new Uint8Array(await crypto.subtle.digest("SHA-256", data)),
    (n) => n.toString(16).padStart(2, "0"),
  ).join("");
}

export function postOnly(request: Request): Response | undefined {
  if (request.method !== "POST") {
    return new Response(null, { status: 405, headers: { Allow: "POST" } });
  }
}

export function env(name: string): string {
  const value = Deno.env.get(name);
  if (!value) throw new Error(`Miljövariabel saknas: ${name}`);
  return value;
}

export function internalHandler(secret: string, run: () => Promise<unknown>) {
  if (secret.length < 32) {
    throw new Error("Intern anropsnyckel måste ha minst 32 tecken");
  }
  return async (request: Request): Promise<Response> => {
    const method = postOnly(request);
    if (method) return method;
    if (
      await sha256(request.headers.get("authorization") ?? "") !==
        await sha256(`Bearer ${secret}`)
    ) return new Response(null, { status: 401 });
    try {
      return Response.json(await run(), {
        headers: { "Cache-Control": "no-store" },
      });
    } catch {
      return Response.json({ error: "Bearbetningen kunde inte slutföras" }, {
        status: 503,
      });
    }
  };
}

export function withCors(
  handler: (request: Request) => Promise<Response>,
  origins: string[],
) {
  const allowed = new Set(origins.map((origin) => new URL(origin).origin));
  return async (request: Request): Promise<Response> => {
    const origin = request.headers.get("origin");
    if (origin && !allowed.has(origin)) {
      return new Response(null, { status: 403 });
    }
    const response = request.method === "OPTIONS"
      ? new Response(null, { status: 204 })
      : await handler(request);
    if (origin) {
      response.headers.set("Access-Control-Allow-Origin", origin);
      response.headers.set("Access-Control-Allow-Methods", "POST, OPTIONS");
      response.headers.set(
        "Access-Control-Allow-Headers",
        "authorization, apikey, content-type, x-client-info",
      );
      response.headers.set("Vary", "Origin");
    }
    return response;
  };
}
