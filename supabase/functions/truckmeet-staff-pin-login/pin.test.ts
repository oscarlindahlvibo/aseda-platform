import { assert, equal } from "../_shared/test.ts";
import { hashPin, verifyPin } from "./crypto.ts";
import { createPinHandler, type PinDependencies } from "./handler.ts";
const pepper = "testvärde-utan-produktionshemligheter-123456";
Deno.test("scrypt: slumpat salt, pepper, fel PIN och okänd/äldre hash", async () => {
  const hash = await hashPin("123456", pepper);
  assert(hash.startsWith("scrypt$32768$8$1$"));
  assert(hash !== await hashPin("123456", pepper));
  assert(await verifyPin("123456", hash, pepper));
  assert(!await verifyPin("654321", hash, pepper));
  assert(!await verifyPin("123456", hash, pepper + "annan"));
  assert(!await verifyPin("123456", null, pepper));
  assert(!await verifyPin("123456", "$2a$10$legacy", pepper));
});
const body = {
  event_id: "00000000-0000-0000-0000-000000000001",
  device_secret: "x".repeat(32),
  login_code: "ABC123",
  pin: "123456",
};
const request = (value: unknown) =>
  new Request("https://local.invalid", {
    method: "POST",
    body: JSON.stringify(value),
  });
function deps(overrides: Partial<PinDependencies> = {}): PinDependencies {
  return {
    begin: () => Promise.resolve({ attempt_id: 1, pin_hash: "hash" }),
    verify: () => Promise.resolve(true),
    finish: () =>
      Promise.resolve({ person_id: "person", profile_id: "profile" }),
    session: () =>
      Promise.resolve({
        access_token: "access",
        refresh_token: "refresh",
        expires_at: 123,
      }),
    trustedIp: () => "127.0.0.1",
    wait: () => Promise.resolve(),
    ...overrides,
  };
}
Deno.test("PIN: session returneras bara efter atomiskt godkänt försök", async () => {
  const response = await createPinHandler(deps())(request(body));
  equal(response.status, 200);
  equal(response.headers.get("cache-control"), "no-store");
  equal(await response.json(), {
    access_token: "access",
    refresh_token: "refresh",
    expires_at: 123,
  });
});
Deno.test("PIN: fel PIN, okänd enhet, spärr och infrastrukturfel har samma svar", async () => {
  let sessions = 0;
  for (
    const overrides of [
      { begin: () => Promise.resolve(null) },
      {
        verify: () => Promise.resolve(false),
        finish: () => Promise.resolve(null),
      },
      { finish: () => Promise.resolve(null) },
      {
        begin: () => {
          throw new Error("databasfel");
        },
      },
    ]
  ) {
    const response = await createPinHandler(
      deps({
        ...overrides,
        session: () => {
          sessions++;
          throw new Error();
        },
      }),
    )(request(body));
    equal(response.status, 401);
    equal(await response.json(), { error: "Fel kod eller PIN" });
  }
  equal(sessions, 0);
});
Deno.test("PIN: bodygräns, format och minimitid gäller även fel", async () => {
  const waits: number[] = [];
  let queries = 0;
  const handler = createPinHandler(deps({
    begin: () => {
      queries++;
      throw new Error();
    },
    now: () => 0,
    wait: (ms) => {
      waits.push(ms);
      return Promise.resolve();
    },
  }));
  equal((await handler(request({ ...body, pin: "bad" }))).status, 401);
  equal(
    (await handler(request({ ...body, device_secret: "x".repeat(5000) })))
      .status,
    401,
  );
  equal(queries, 0);
  equal(waits, [1000, 1000]);
  equal((await handler(new Request("https://local.invalid"))).status, 405);
});
