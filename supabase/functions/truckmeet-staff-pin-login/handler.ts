import { jsonBody, postOnly, sha256, uuid } from "../_shared/http.ts";
export type Challenge = { attempt_id: number; pin_hash: string | null };
export type Session = {
  access_token: string;
  refresh_token: string;
  expires_at: number;
};
export interface PinDependencies {
  begin(
    deviceHash: string,
    eventId: string,
    code: string,
    ip: string,
  ): Promise<Challenge | null>;
  verify(pin: string, hash: string | null): Promise<boolean>;
  finish(
    attempt: number,
    ok: boolean,
  ): Promise<{ person_id: string; profile_id: string } | null>;
  session(person: { person_id: string; profile_id: string }): Promise<Session>;
  // Endast reverse proxyns överskrivna header får användas, aldrig godtycklig X-Forwarded-For.
  trustedIp(request: Request): string;
  wait?: (ms: number) => Promise<void>;
  now?: () => number;
}
export function createPinHandler(deps: PinDependencies) {
  const now = deps.now ?? Date.now;
  return async (request: Request): Promise<Response> => {
    const method = postOnly(request);
    if (method) return method;
    const started = now();
    let result: Session | undefined;
    try {
      const { event_id, device_secret, login_code, pin } = await jsonBody(
        request,
      );
      if (
        typeof event_id !== "string" || !uuid.test(event_id) ||
        typeof device_secret !== "string" || device_secret.length < 32 ||
        device_secret.length > 256 || typeof login_code !== "string" ||
        !/^[A-Z0-9]{6}$/.test(login_code) || typeof pin !== "string" ||
        !/^\d{6}$/.test(pin)
      ) throw new Error("invalid_input");
      const challenge = await deps.begin(
        await sha256(device_secret),
        event_id,
        login_code,
        deps.trustedIp(request),
      );
      const ok = await deps.verify(pin, challenge?.pin_hash ?? null);
      const person = challenge
        ? await deps.finish(challenge.attempt_id, ok)
        : null;
      if (person) result = await deps.session(person);
    } catch { /* Inga PIN, koder, länkar eller tokens i loggen. */ }
    await (deps.wait ??
      ((ms) => new Promise((resolve) => setTimeout(resolve, ms))))(
        Math.max(0, 1000 - (now() - started)),
      );
    return Response.json(result ?? { error: "Fel kod eller PIN" }, {
      status: result ? 200 : 401,
      headers: { "Cache-Control": "no-store" },
    });
  };
}
