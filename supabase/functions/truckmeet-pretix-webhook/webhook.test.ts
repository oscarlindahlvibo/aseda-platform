import { strict as assert } from 'node:assert';
import { createHmac } from 'node:crypto';
import { test } from 'node:test';
import { createWebhookHandler } from './handler.ts';
import { importSigningKey, verifySignature } from './signature.ts';

const secret = 'lokal testnyckel';
const timestamp = '1790000000';
const now = () => Number(timestamp) * 1000;
const key = importSigningKey(secret);
const order =
  '{"organizer":"aseda","event":"prov","action":"pretix.event.order.paid","notification_id":42,"code":"ABC12","name":"Åsa"}';

function sign(body: string, seconds = timestamp): string {
  return 'sha256=' +
    createHmac('sha256', secret).update(seconds + '.').update(body).digest(
      'hex',
    );
}

function request(
  body: string,
  signature = sign(body),
  seconds = timestamp,
): Request {
  return new Request('https://webhook.example.test', {
    method: 'POST',
    headers: { 'x-pretix-timestamp': seconds, 'x-pretix-signature': signature },
    body,
  });
}

test('HMAC verifieras över råa UTF-8-byte och tidsstämpeln', async () => {
  const bytes = new TextEncoder().encode(order);
  assert.equal(
    await verifySignature(await key, bytes, timestamp, sign(order), now()),
    Number(timestamp),
  );
  assert.equal(
    await verifySignature(
      await key,
      bytes,
      timestamp,
      sign(order + ' '),
      now(),
    ),
    null,
  );
  const alteredTimestamp = String(Number(timestamp) - 1);
  assert.equal(
    await verifySignature(
      await key,
      bytes,
      alteredTimestamp,
      sign(order),
      now(),
    ),
    null,
  );
});

test('Saknade, felaktiga, gamla och framtida signaturer avvisas', async () => {
  const bytes = new TextEncoder().encode(order);
  const samples = [
    [timestamp, null],
    [null, sign(order)],
    [timestamp, 'sha256=ffffffff'],
    [timestamp, sign(order, '1790000000').replace('sha256=', '')],
    ['1789999699', sign(order, '1789999699')],
    ['1790000301', sign(order, '1790000301')],
  ];
  for (const [seconds, mac] of samples) {
    assert.equal(
      await verifySignature(await key, bytes, seconds, mac, now()),
      null,
    );
  }
});

test('Mottagaren skickar bara verifierade och godkända metadata till inkorgen', async () => {
  const deliveries: unknown[] = [];
  const handler = createWebhookHandler(key, async (payload, signedAt) => {
    deliveries.push({ ...payload, signedAt });
    return { duplicate: deliveries.length > 1 };
  }, now);
  assert.equal((await handler(request(order + ' ', sign(order)))).status, 401);
  assert.equal((await handler(request('{'))).status, 202);
  assert.equal(
    (await handler(
      request(order.replace('"notification_id":42', '"notification_id":1.5')),
    )).status,
    202,
  );
  assert.equal((await handler(request(' '.repeat(16 * 1024 + 1)))).status, 413);
  assert.equal(
    (await handler(new Request('https://webhook.example.test'))).status,
    405,
  );
  assert.equal(deliveries.length, 0);

  const first = await handler(request(order));
  assert.equal(first.status, 200);
  assert.deepEqual(await first.json(), { ok: true, duplicate: false });
  assert.equal(Object.hasOwn(deliveries[0] as object, 'name'), false);
  assert.equal(
    (deliveries[0] as { notification_id: string }).notification_id,
    '42',
  );
  const second = await handler(request(order));
  assert.deepEqual(await second.json(), { ok: true, duplicate: true });
});

test('Misslyckad databasskrivning signalerar retry', async () => {
  const handler = createWebhookHandler(key, async () => {
    throw new Error('testfel');
  }, now);
  assert.equal((await handler(request(order))).status, 503);
});

test('En verifierad signal för ett okänt event får 202', async () => {
  const handler = createWebhookHandler(
    key,
    async () => ({ ignored: true }),
    now,
  );
  assert.equal((await handler(request(order))).status, 202);
});
