import { env, internalHandler } from "../_shared/http.ts";
import { Supabase } from "../_shared/supabase.ts";
import { PretixApi } from "./api.ts";
import { type EventConfig, runWorker, type Store } from "./worker.ts";
const db = new Supabase(env("SUPABASE_URL"), env("SUPABASE_SERVICE_ROLE_KEY"));
const allowed = env("PRETIX_ALLOWED_BASE_URLS").split(",").map((s) =>
  new URL(s.trim().replace(/\/?$/, "/")).href
);
const store: Store = {
  rpc: (name, args) => db.rpc("ticketing", name, args),
  async config(event) {
    const [config] = await db.select<EventConfig>(
      "ticketing",
      "pretix_events",
      `id=eq.${event}&select=base_url,organizer_slug,event_slug,token_read_key,event_id,mode,testmode`,
    );
    if (!config) throw new Error("missing_event");
    return config;
  },
  async checkpoint(event, kind) {
    const [state] = await db.select<{ value: Record<string, unknown> }>(
      "ticketing",
      "integration_sync_state",
      `pretix_event_id=eq.${event}&key=eq.checkpoint:${kind}&select=value`,
    );
    return state?.value ?? null;
  },
};
Deno.serve(
  internalHandler(
    env("PRETIX_WORKER_SECRET"),
    () =>
      runWorker(store, (config) => {
        if (
          !/^PRETIX_TOKEN_READ(?:_[A-Z0-9_]+)?$/.test(config.token_read_key)
        ) {
          throw new Error("invalid_token_key");
        }
        return new PretixApi(
          config.base_url,
          config.organizer_slug,
          config.event_slug,
          env(config.token_read_key),
          allowed,
          (pause) =>
            db.rpc<number>("ticketing", "take_api_tokens", {
              p_key: "pretix:read",
              p_n: 1,
              p_pause: pause ? `${pause} seconds` : null,
            }),
        );
      }),
  ),
);
