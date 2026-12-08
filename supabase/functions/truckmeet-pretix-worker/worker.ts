import { PretixApi, type Row, WorkerError } from "./api.ts";
import { checkins, orderSnapshot, rows, text } from "./normalize.ts";
export type Job = {
  id: string;
  pretix_event_id: string;
  kind: string;
  lease_token: string;
  args: Row;
};
export type EventConfig = {
  base_url: string;
  organizer_slug: string;
  event_slug: string;
  token_read_key: string;
  event_id: string;
  mode: string;
  testmode: boolean;
};
export interface Store {
  rpc<T>(name: string, args?: Row): Promise<T>;
  config(event: string): Promise<EventConfig>;
  checkpoint(event: string, kind: string): Promise<Row | null>;
}
function code(value: unknown): string {
  if (typeof value !== "string" || !/^[A-Z0-9]{1,32}$/.test(value)) {
    throw new WorkerError("invalid_code", undefined, true);
  }
  return value;
}
function id(value: unknown): string {
  if (!/^[1-9]\d{0,15}$/.test(String(value))) {
    throw new WorkerError("invalid_id", undefined, true);
  }
  return String(value);
}
export async function processJob(
  job: Job,
  db: Store,
  api: PretixApi,
  config: EventConfig,
): Promise<void> {
  const captured = new Date().toISOString();
  const apply = <T>(name: string, args: Row) =>
    db.rpc<T>(name, { p_event: job.pretix_event_id, ...args });
  const eventData = async () => await api.get("");
  const applyOrder = async (order: Row, currency: string) => {
    await apply("pretix_apply_order", orderSnapshot(order, currency));
    for (const pos of rows(order.positions)) {
      await apply("pretix_apply_checkins", {
        p_position: pos.id,
        p_captured_at: captured,
        p_checkins: checkins(pos),
      });
    }
  };
  if (job.kind === "sync_order") {
    const orderCode = code(job.args.code);
    let order: Row;
    try {
      order = await api.get(`orders/${orderCode}/`);
    } catch (error) {
      if (error instanceof WorkerError && error.code === "pretix_404") {
        await apply("pretix_tombstone_order", {
          p_code: orderCode,
          p_captured_at: captured,
        });
        return;
      }
      throw error;
    }
    if (order.code !== orderCode) throw new WorkerError("wrong_order");
    await applyOrder(order, String((await eventData()).currency));
  } else if (job.kind === "sync_checkin") {
    const pos = await api.get(`orderpositions/${id(job.args.position_id)}/`);
    const orderCode = typeof pos.order === "string" ? pos.order : null;
    await applyOrder(
      await api.get(`orders/${code(orderCode)}/`),
      String((await eventData()).currency),
    );
  } else if (job.kind === "sync_catalog") {
    const event = await eventData();
    const items = await api.all("items/");
    const categories = await api.all("categories/");
    const lists = await api.all("checkinlists/");
    await apply("pretix_apply_catalog", {
      p_captured_at: captured,
      p_event_data: event,
      p_items: items.map((i) => ({
        pretix_item_id: i.id,
        name: text(i.name),
        description: text(i.description),
        category_name: text(categories.find((c) => c.id === i.category)?.name),
        default_price: i.default_price,
        currency: event.currency,
        tax_rate: i.tax_rate,
        active: i.active,
        admission: i.admission,
        require_voucher: i.require_voucher,
        hidden: i.hide_without_voucher,
        available_from: i.available_from,
        available_until: i.available_until,
        max_per_order: i.max_per_order,
        sort_order: i.position,
      })),
      p_variations: items.flatMap((i) =>
        rows(i.variations).map((v) => ({
          pretix_item_id: i.id,
          pretix_variation_id: v.id,
          name: text(v.value),
          price: v.default_price,
          active: v.active,
        }))
      ),
      p_checkin_lists: lists.map((l) => ({
        ...l,
        pretix_list_id: l.id,
        name: text(l.name),
      })),
    });
  } else if (job.kind === "refresh_quotas") {
    const quotas: Row[] = [];
    for (const q of await api.all("quotas/")) {
      const availability = await api.get(`quotas/${id(q.id)}/availability/`);
      quotas.push({
        ...availability,
        pretix_quota_id: q.id,
        name: text(q.name),
        size: q.size,
        closed: q.closed,
        close_when_sold_out: q.close_when_sold_out,
        item_ids: q.items,
        variation_ids: q.variations,
        available: availability.available === true ||
          availability.available === "ok",
        available_number: availability.available_number,
      });
    }
    await apply("pretix_apply_quotas", {
      p_captured_at: captured,
      p_quotas: quotas,
    });
  } else if (job.kind === "sync_vouchers") {
    const vouchers = await api.all("vouchers/");
    await apply("pretix_apply_vouchers", {
      p_captured_at: captured,
      p_vouchers: vouchers.map((v) => ({
        ...v,
        pretix_voucher_id: v.id,
        item_id: v.item,
        variation_id: v.variation,
        quota_id: v.quota,
        code: undefined,
      })),
    });
  } else if (
    ["poll_orders", "backfill_orders", "reconcile"].includes(job.kind)
  ) {
    // En sida per lease. Sidmarkören flyttas först efter att varje order skrivits.
    const keyKind = job.kind === "reconcile" ? "backfill_orders" : job.kind;
    if (job.kind === "reconcile") {
      await db.rpc("integration_enqueue", {
        p_kind: "backfill_orders",
        p_event: job.pretix_event_id,
        p_dedupe: "event",
        p_args: {},
      });
      return;
    }
    const checkpoint = await db.checkpoint(job.pretix_event_id, keyKind);
    const start = checkpoint?.next
      ? String(checkpoint.next)
      : `orders/?ordering=datetime${
        job.kind === "poll_orders" && checkpoint?.since
          ? `&modified_since=${encodeURIComponent(String(checkpoint.since))}`
          : ""
      }`;
    const page = await api.page(start);
    const currency = String((await eventData()).currency);
    for (const order of page.results) await applyOrder(order, currency);
    const next = {
      next: page.next,
      since: page.next
        ? checkpoint?.since ?? null
        : new Date(Date.parse(String(checkpoint?.started ?? captured)) - 60000)
          .toISOString(),
      started: page.next ? checkpoint?.started ?? captured : null,
    };
    const ok = await db.rpc<boolean>("integration_checkpoint", {
      p_id: job.id,
      p_lease_token: job.lease_token,
      p_checkpoint: next,
    });
    if (!ok) throw new WorkerError("lease_lost");
    if (page.next) throw new WorkerError("continue_page", 1);
  } else if (job.kind === "refresh_checkin_stats") {
    if (config.mode !== "live" || config.testmode) return;
    // Beräkna ur kompletta ordar för att uttryckligen utesluta testordrar.
    const orders = (await api.all("orders/?testmode=false")).filter((o) =>
      o.testmode === false && o.status === "p"
    );
    const positions = orders.flatMap((o) => rows(o.positions)).filter((p) =>
      !p.canceled
    );
    for (const list of await api.all("checkinlists/")) {
      const matching = positions.filter((p) =>
        list.all_products === true ||
        (Array.isArray(list.limit_products) &&
          list.limit_products.includes(p.item))
      );
      const histories = matching.map((p) =>
        rows(p.checkins).filter((c) => c.list === list.id).sort((a, b) =>
          Date.parse(String(a.datetime)) - Date.parse(String(b.datetime))
        )
      );
      await apply("pretix_apply_checkin_stats", {
        p_list: list.id,
        p_captured_at: captured,
        p_position_count: matching.length,
        p_checkin_count: histories.reduce(
          (n, h) => n + h.filter((c) => c.type === "entry").length,
          0,
        ),
        p_inside_count: histories.filter((h) =>
          h.at(-1)?.type === "entry"
        ).length,
        p_per_item: [],
      });
    }
  } else {
    throw new WorkerError("unsupported_job", undefined, true);
  }
}
export async function runWorker(
  db: Store,
  makeApi: (config: EventConfig) => PretixApi,
): Promise<{ processed: number }> {
  await db.rpc("integration_schedule_jobs");
  // Ett jobb åt gången: ingen lease förbrukas i väntan på föregående jobb.
  const jobs = await db.rpc<Job[]>("integration_claim_jobs", {
    p_worker: `edge-${crypto.randomUUID()}`,
    p_limit: 1,
    p_lease: "2 minutes",
  });
  for (const job of jobs) {
    let error: WorkerError | undefined;
    try {
      const config = await db.config(job.pretix_event_id);
      await processJob(job, db, makeApi(config), config);
    } catch (e) {
      error = e instanceof WorkerError ? e : new WorkerError("worker_failed");
    }
    const finished = await db.rpc<boolean>("integration_finish_job", {
      p_id: job.id,
      p_lease_token: job.lease_token,
      p_ok: !error,
      p_error_code: error?.code ?? null,
      p_permanent: error?.permanent ?? false,
      p_retry_after: error?.retrySeconds
        ? `${error.retrySeconds} seconds`
        : null,
    });
    if (!finished) throw new WorkerError("lease_lost");
  }
  return { processed: jobs.length };
}
