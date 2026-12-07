const MAX_SIGNATURE_AGE_SECONDS = 300;
const encoder = new TextEncoder();

export function importSigningKey(secret: string): Promise<CryptoKey> {
  return crypto.subtle.importKey(
    'raw',
    encoder.encode(secret),
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['verify'],
  );
}

export async function verifySignature(
  key: CryptoKey,
  body: Uint8Array<ArrayBuffer>,
  timestamp: string | null,
  signature: string | null,
  now = Date.now(),
): Promise<number | null> {
  if (
    !timestamp || !/^\d{10}$/.test(timestamp) || !signature ||
    !/^sha256=[0-9a-f]{64}$/i.test(signature)
  ) {
    return null;
  }

  const seconds = Number(timestamp);
  if (Math.abs(Math.floor(now / 1000) - seconds) > MAX_SIGNATURE_AGE_SECONDS) {
    return null;
  }

  const prefix = encoder.encode(timestamp + '.');
  const message = new Uint8Array(prefix.length + body.length);
  message.set(prefix);
  message.set(body, prefix.length);
  const mac = Uint8Array.from(
    signature.slice(7).match(/../g)!,
    (byte) => Number.parseInt(byte, 16),
  );

  return await crypto.subtle.verify('HMAC', key, mac, message) ? seconds : null;
}
