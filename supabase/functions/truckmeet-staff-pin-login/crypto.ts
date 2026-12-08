import { scrypt, timingSafeEqual } from "node:crypto";
const N = 32768, r = 8, p = 1;
const hex = (data: Uint8Array): string =>
  Array.from(data, (n) => n.toString(16).padStart(2, "0")).join("");
const unhex = (value: string): Uint8Array =>
  Uint8Array.from(value.match(/../g) ?? [], (v) => parseInt(v, 16));
async function derive(
  pin: string,
  pepper: string,
  salt: string,
): Promise<Uint8Array> {
  if (pepper.length < 32) {
    throw new Error("PIN_PEPPER måste ha minst 32 tecken");
  }
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(pepper),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const material = hex(
    new Uint8Array(
      await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(pin)),
    ),
  );
  return await new Promise((resolve, reject) =>
    scrypt(
      material,
      unhex(salt),
      32,
      { N, r, p, maxmem: 64 * 1024 * 1024 },
      (err, result) => err ? reject(err) : resolve(result),
    )
  );
}
export async function hashPin(pin: string, pepper: string): Promise<string> {
  if (!/^\d{6}$/.test(pin)) throw new Error("PIN ska ha sex siffror");
  const salt = hex(crypto.getRandomValues(new Uint8Array(16)));
  return `scrypt$${N}$${r}$${p}$${salt}$${
    hex(await derive(pin, pepper, salt))
  }`;
}
export async function verifyPin(
  pin: string,
  hash: string | null,
  pepper: string,
): Promise<boolean> {
  const match = hash?.match(
    /^scrypt\$32768\$8\$1\$([a-f0-9]{32})\$([a-f0-9]{64})$/,
  );
  // Samma KDF även för okänd kod, låst person eller äldre bcrypt-hash.
  const actual = await derive(pin, pepper, match?.[1] ?? "0".repeat(32));
  return timingSafeEqual(actual, unhex(match?.[2] ?? "0".repeat(64))) &&
    !!match;
}
