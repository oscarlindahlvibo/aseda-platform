import { env, withCors } from "../_shared/http.ts";
import { Supabase } from "../_shared/supabase.ts";
import { type Challenge, createPinHandler } from "./handler.ts";
import { verifyPin } from "./crypto.ts";
import { shadowSession } from "./session.ts";
const db = new Supabase(env("SUPABASE_URL"), env("SUPABASE_SERVICE_ROLE_KEY"));
const pepper = env("PIN_PEPPER");
const ipHeader = env("PIN_TRUSTED_IP_HEADER");
Deno.serve(withCors(
  createPinHandler({
    trustedIp: (request) => {
      const ip = request.headers.get(ipHeader);
      if (!ip) throw new Error("missing_ip");
      return ip;
    },
    begin: (hash, event, code, ip) =>
      db.rpc<Challenge | null>("core", "edge_pin_begin", {
        p_device_hash: hash,
        p_event: event,
        p_code: code,
        p_ip: ip,
      }),
    verify: (pin, hash) => verifyPin(pin, hash, pepper),
    finish: (attempt, ok) =>
      db.rpc("core", "edge_pin_finish", { p_attempt: attempt, p_ok: ok }),
    session: (person) => shadowSession(db, person),
  }),
  env("APP_ORIGINS").split(",").map((s) => s.trim()),
));
