import { assert, equal, rejects } from "../_shared/test.ts";
import { PretixApi, retryAfter, WorkerError } from "./api.ts";
import { orderSnapshot } from "./normalize.ts";
import {
  type EventConfig,
  type Job,
  processJob,
  runWorker,
  type Store,
} from "./worker.ts";
const config: EventConfig = {
  base_url: "https://pretix.invalid/",
  organizer_slug: "org",
  event_slug: "event",
  token_read_key: "PRETIX_TOKEN_READ",
  event_id: "event",
  mode: "live",
  testmode: false,
};
const job: Job = {
  id: "job",
  lease_token: "lease",
  pretix_event_id: "event",
  kind: "sync_order",
  args: { code: "ABCDE" },
};
function api(transport: typeof fetch, budget = () => Promise.resolve(0)) {
  return new PretixApi(
    config.base_url,
    "org",
    "event",
    "test-token",
    [config.base_url],
    budget,
    transport,
  );
}
Deno.test("Pretix: sidlänkar och redirects får inte läcka token", async () => {
  let calls = 0;
  const client = api((_url, options) => {
    calls++;
    equal(options?.redirect, "error");
    return Promise.resolve(
      Response.json({ results: [], next: "https://evil.invalid/api" }),
    );
  });
  await rejects(() => client.all("items/"));
  equal(calls, 1);
  for (
    const path of [
      "https://evil.invalid/",
      "/api/v1/organizers/other/events/event/items/",
      "https://user@pretix.invalid/api/v1/organizers/org/events/event/items/",
    ]
  ) await rejects(() => client.get(path));
  equal(calls, 1);
});
Deno.test("Pretix: gemensam API-budget, 429 och Retry-After", async () => {
  let fetched = false;
  await rejects(() =>
    api(() => {
      fetched = true;
      throw new Error();
    }, () => Promise.resolve(3)).get("items/")
  );
  assert(!fetched);
  const pauses: (number | undefined)[] = [];
  const client = new PretixApi(
    config.base_url,
    "org",
    "event",
    "token",
    [config.base_url],
    (p) => {
      pauses.push(p);
      return Promise.resolve(0);
    },
    () =>
      Promise.resolve(
        new Response(null, { status: 429, headers: { "Retry-After": "120" } }),
      ),
  );
  try {
    await client.get("items/");
    throw new Error();
  } catch (e) {
    assert(e instanceof WorkerError);
    equal(e.retrySeconds, 120);
  }
  equal(pauses, [undefined, 120]);
  equal(retryAfter("bogus"), 60);
  equal(retryAfter("999999999"), 21600);
});
Deno.test("Pretix: saknad/ogiltig order avvisas, hemliga positionsfält kopieras inte", async () => {
  await rejects(() => orderSnapshot({ code: "ABCDE" }, "SEK"));
  const result = orderSnapshot({
    code: "ABCDE",
    status: "p",
    last_modified: "2026-12-01T10:00:00Z",
    total: "100.00",
    positions: [{ id: 1, secret: "SECRET", answers: [] }],
    payments: [],
    refunds: [],
  }, "SEK");
  assert(!JSON.stringify(result).includes("SECRET"));
});
function store(overrides: Partial<Store> = {}): Store {
  return {
    rpc: <T>() => Promise.resolve(true as T),
    config: () => Promise.resolve(config),
    checkpoint: () => Promise.resolve(null),
    ...overrides,
  };
}
Deno.test("Pretix: 404 ger tombstone, andra fel raderar aldrig order", async () => {
  const calls: string[] = [];
  const db = store({
    rpc: <T>(name: string) => {
      calls.push(name);
      return Promise.resolve(true as T);
    },
  });
  await processJob(
    job,
    db,
    api(() => Promise.resolve(new Response(null, { status: 404 }))),
    config,
  );
  equal(calls, ["pretix_tombstone_order"]);
  calls.length = 0;
  await rejects(() =>
    processJob(
      job,
      db,
      api(() => Promise.resolve(new Response(null, { status: 500 }))),
      config,
    )
  );
  equal(calls, []);
});
Deno.test("Pretix: finish använder lease, DB-backoff och permanenta konfigurationsfel", async () => {
  const calls: { name: string; args: unknown }[] = [];
  const db = store({
    rpc: <T>(name: string, args?: Record<string, unknown>) => {
      calls.push({ name, args });
      return Promise.resolve(
        (name === "integration_claim_jobs" ? [job] : true) as T,
      );
    },
  });
  await runWorker(db, () => {
    throw new WorkerError("invalid_configuration", undefined, true);
  });
  const finish = calls.at(-1)!;
  equal(finish.name, "integration_finish_job");
  equal((finish.args as Record<string, unknown>).p_lease_token, "lease");
  equal((finish.args as Record<string, unknown>).p_permanent, true);
  equal((finish.args as Record<string, unknown>).p_ok, false);
});
Deno.test("Pretix: watermark flyttas bara efter komplett sida och giltig lease", async () => {
  const calls: string[] = [];
  const db = store({
    rpc: <T>(name: string) => {
      calls.push(name);
      return Promise.resolve(false as T);
    },
  });
  const client = api((url) =>
    Promise.resolve(
      Response.json(
        String(url).includes("orders/")
          ? { results: [], next: null }
          : { currency: "SEK" },
      ),
    )
  );
  await rejects(() =>
    processJob({ ...job, kind: "poll_orders" }, db, client, config)
  );
  equal(calls, ["integration_checkpoint"]);
});

Deno.test("Pretix: komplett katalog normaliseras och skickas till atomisk apply-RPC", async () => {
  const calls: { name: string; args: Record<string, unknown> }[] = [];
  const db = store({
    rpc: <T>(name: string, args: Record<string, unknown> = {}) => {
      calls.push({ name, args });
      return Promise.resolve(true as T);
    },
  });
  const client = api((url) => {
    const path = new URL(String(url)).pathname;
    if (path.endsWith("/items/")) {
      return Promise.resolve(
        Response.json({
          results: [{
            id: 1,
            name: { sv: "Besökare" },
            category: 2,
            default_price: "100.00",
            variations: [{ id: 3, value: { sv: "Helg" }, active: true }],
          }],
          next: null,
        }),
      );
    }
    if (path.endsWith("/categories/")) {
      return Promise.resolve(
        Response.json({
          results: [{ id: 2, name: { sv: "Biljetter" } }],
          next: null,
        }),
      );
    }
    if (path.endsWith("/checkinlists/")) {
      return Promise.resolve(
        Response.json({
          results: [{ id: 4, name: "Entré", all_products: true }],
          next: null,
        }),
      );
    }
    return Promise.resolve(
      Response.json({ currency: "SEK", is_live: true, testmode: false }),
    );
  });
  await processJob({ ...job, kind: "sync_catalog" }, db, client, config);
  equal(calls.length, 1);
  equal(calls[0].name, "pretix_apply_catalog");
  const item = (calls[0].args.p_items as Record<string, unknown>[])[0];
  equal(item.pretix_item_id, 1);
  equal(item.name, "Besökare");
  equal(item.category_name, "Biljetter");
  equal(item.currency, "SEK");
  assert(!("role" in item));
  assert(!("public_listed" in item));
});
Deno.test("Pretix: fel på senare katalogsida ersätter aldrig befintlig läsmodell", async () => {
  let writes = 0;
  const db = store({
    rpc: <T>() => {
      writes++;
      return Promise.resolve(true as T);
    },
  });
  const client = api((url) => {
    const u = new URL(String(url));
    if (u.search) return Promise.resolve(new Response(null, { status: 500 }));
    if (u.pathname.endsWith("/items/")) {
      return Promise.resolve(Response.json({ results: [], next: "?page=2" }));
    }
    return Promise.resolve(Response.json({ currency: "SEK" }));
  });
  await rejects(() =>
    processJob({ ...job, kind: "sync_catalog" }, db, client, config)
  );
  equal(writes, 0);
});
