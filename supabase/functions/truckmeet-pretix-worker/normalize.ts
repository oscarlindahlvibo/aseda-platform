import type { Row } from "./api.ts";
export const rows = (value: unknown): Row[] => {
  if (
    !Array.isArray(value) ||
    !value.every((v) => v && typeof v === "object" && !Array.isArray(v))
  ) throw new Error("incomplete_snapshot");
  return value;
};
export const text = (value: unknown): string => {
  if (typeof value === "string") return value;
  if (value && typeof value === "object") {
    const v = value as Record<string, unknown>;
    return String(v.sv ?? v.en ?? Object.values(v)[0] ?? "");
  }
  return "";
};
export function orderSnapshot(order: Row, currency: string) {
  if (
    typeof order.code !== "string" || !/^[A-Z0-9]{1,32}$/.test(order.code) ||
    !["n", "p", "e", "c"].includes(String(order.status)) ||
    !Number.isFinite(Date.parse(String(order.last_modified)))
  ) throw new Error("invalid_order");
  return {
    p_order: {
      pretix_order_id: order.code,
      status_code: order.status,
      testmode: order.testmode,
      currency,
      total: order.total,
      email: order.email,
      name: order.name,
      sales_channel: order.sales_channel,
      require_approval: order.require_approval,
      pretix_last_modified: order.last_modified,
      cancellation_date: order.cancellation_date,
      anonymized: order.anonymized === true,
    },
    p_positions: rows(order.positions).map((p) => ({
      pretix_position_id: p.id,
      positionid: p.positionid,
      item_id: p.item,
      variation_id: p.variation,
      price: p.price,
      canceled: p.canceled,
      addon_to: p.addon_to,
      attendee_name: p.attendee_name,
      attendee_email: p.attendee_email,
      blocked: p.blocked,
      valid_from: p.valid_from,
      valid_until: p.valid_until,
      answers: rows(p.answers).map((a) => ({
        question_identifier: a.question_identifier,
        answer: a.answer,
        option_identifiers: a.option_identifiers ?? [],
      })),
    })),
    p_payments: rows(order.payments).map((p) => ({
      pretix_payment_id: p.local_id,
      provider: p.provider,
      state: p.state,
      amount: p.amount,
      created_at: p.created,
      payment_date: p.payment_date,
    })),
    p_refunds: rows(order.refunds).map((p) => ({
      pretix_refund_id: p.local_id,
      provider: p.provider,
      state: p.state,
      source: p.source,
      amount: p.amount,
      created_at: p.created,
      execution_date: p.execution_date,
    })),
  };
}
export function checkins(position: Row): Row[] {
  return rows(position.checkins).map((c) => ({
    pretix_list_id: c.list,
    type: c.type,
    occurred_at: c.datetime,
    gate: c.gate,
    device: c.device,
    auto_checked_in: c.auto_checked_in ?? false,
  }));
}
