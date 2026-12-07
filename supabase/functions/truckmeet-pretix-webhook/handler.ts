import { verifySignature } from './signature.ts';

const MAX_BODY_BYTES = 16 * 1024;

type Delivery = {
  organizer: string;
  event: string;
  action: string;
  notification_id?: string;
  code?: string;
  orderposition_id?: string;
  checkin_list?: string;
};

type IngestResult = { duplicate?: boolean; ignored?: boolean };

async function readBody(
  request: Request,
): Promise<Uint8Array<ArrayBuffer> | null> {
  if (Number(request.headers.get('content-length')) > MAX_BODY_BYTES) {
    return null;
  }
  if (!request.body) return new Uint8Array();

  const reader = request.body.getReader();
  const buffer = new Uint8Array(MAX_BODY_BYTES);
  let length = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) return buffer.subarray(0, length);
      if (length + value.length > MAX_BODY_BYTES) {
        void reader.cancel().catch(() => undefined);
        return null;
      }
      buffer.set(value, length);
      length += value.length;
    }
  } finally {
    reader.releaseLock();
  }
}

function positiveInteger(value: unknown, digits: number): string | undefined {
  if (
    typeof value !== 'string' &&
    !(typeof value === 'number' && Number.isSafeInteger(value))
  ) return;
  const text = String(value);
  if (text.length <= digits && /^[1-9]\d*$/.test(text)) return text;
}

function parseDelivery(body: Uint8Array<ArrayBuffer>): Delivery | null {
  const value: unknown = JSON.parse(
    new TextDecoder('utf-8', { fatal: true }).decode(body),
  );
  if (typeof value !== 'object' || value === null || Array.isArray(value)) {
    return null;
  }
  const {
    organizer,
    event,
    action,
    code,
    notification_id,
    orderposition_id,
    checkin_list,
  } = value as Record<string, unknown>;
  if (
    typeof organizer !== 'string' ||
    !/^[a-zA-Z0-9_-]{1,120}$/.test(organizer) ||
    typeof event !== 'string' || !/^[a-zA-Z0-9_-]{1,120}$/.test(event) ||
    typeof action !== 'string' || !/^[a-z0-9_.]{1,160}$/.test(action) ||
    (code != null &&
      (typeof code !== 'string' || !/^[A-Z0-9]{1,32}$/.test(code)))
  ) {
    return null;
  }

  const notification = positiveInteger(notification_id, 32);
  const position = positiveInteger(orderposition_id, 19);
  const list = positiveInteger(checkin_list, 19);
  if (
    (notification_id != null && !notification) ||
    (orderposition_id != null &&
      (!position || BigInt(position) > 9223372036854775807n)) ||
    (checkin_list != null && (!list || BigInt(list) > 9223372036854775807n))
  ) {
    return null;
  }

  return {
    organizer,
    event,
    action,
    code: code ?? undefined,
    notification_id: notification,
    orderposition_id: position,
    checkin_list: list,
  };
}

export function createWebhookHandler(
  key: Promise<CryptoKey>,
  ingest: (delivery: Delivery, signedAt: number) => Promise<IngestResult>,
  now = Date.now,
): (request: Request) => Promise<Response> {
  return async (request) => {
    if (request.method !== 'POST') {
      return new Response(null, { status: 405, headers: { Allow: 'POST' } });
    }

    let body: Uint8Array<ArrayBuffer> | null;
    try {
      body = await readBody(request);
    } catch {
      return new Response(null, { status: 400 });
    }
    if (!body) return new Response(null, { status: 413 });

    const signedAt = await verifySignature(
      await key,
      body,
      request.headers.get('x-pretix-timestamp'),
      request.headers.get('x-pretix-signature'),
      now(),
    );
    if (signedAt === null) return new Response(null, { status: 401 });

    let delivery: Delivery | null;
    try {
      delivery = parseDelivery(body);
    } catch {
      return new Response(null, { status: 202 });
    }
    if (!delivery) return new Response(null, { status: 202 });

    try {
      const result = await ingest(delivery, signedAt);
      return Response.json({ ok: true, duplicate: result.duplicate ?? false }, {
        status: result.ignored ? 202 : 200,
      });
    } catch {
      return new Response(null, { status: 503 });
    }
  };
}
