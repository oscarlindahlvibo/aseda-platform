import { equal } from "./test.ts";
import { withCors } from "./http.ts";
Deno.test("CORS: endast tillåtna ursprung, fungerande preflight", async () => {
  let calls = 0;
  const handler = withCors(() => {
    calls++;
    return Promise.resolve(Response.json({ ok: true }));
  }, ["https://personal.invalid"]);
  equal(
    (await handler(
      new Request("https://edge.invalid", {
        headers: { Origin: "https://evil.invalid" },
      }),
    )).status,
    403,
  );
  const response = await handler(
    new Request("https://edge.invalid", {
      method: "OPTIONS",
      headers: { Origin: "https://personal.invalid" },
    }),
  );
  equal(response.status, 204);
  equal(
    response.headers.get("access-control-allow-origin"),
    "https://personal.invalid",
  );
  equal(calls, 0);
});
