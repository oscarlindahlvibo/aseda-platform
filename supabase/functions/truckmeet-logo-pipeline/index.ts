import {
  bytes,
  env,
  jsonBody,
  postOnly,
  uuid,
  withCors,
} from "../_shared/http.ts";
import { Supabase } from "../_shared/supabase.ts";
import { type Logo, processLogo } from "./pipeline.ts";
import { createRenderer } from "./renderer.ts";
const db = new Supabase(env("SUPABASE_URL"), env("SUPABASE_SERVICE_ROLE_KEY"));
const rasterize = await createRenderer(
  await Deno.readFile(env("LOGO_MAGICK_WASM_PATH")),
);
Deno.serve(withCors(async (request) => {
  const method = postOnly(request);
  if (method) return method;
  try {
    const bearer = request.headers.get("authorization")?.replace(
      /^Bearer /,
      "",
    );
    if (!bearer) return new Response(null, { status: 401 });
    const { logo_id } = await jsonBody(request);
    if (typeof logo_id !== "string" || !uuid.test(logo_id)) {
      return new Response(null, { status: 400 });
    }
    // Läs som användaren först: en giltig token och sponsor.read räcker inte för skrivning.
    const rows = await db.request<Logo[]>(
      `/rest/v1/sponsor_logo_versions?id=eq.${logo_id}&select=*`,
      {},
      "sponsor",
      bearer,
    );
    const logo = rows[0];
    if (!logo) return new Response(null, { status: 403 });
    const canWrite = await db.rpc<boolean>("core", "has_permission", {
      p_permission: "sponsor.write",
      p_event_id: logo.event_id,
    }, bearer) ||
      await db.rpc<boolean>("core", "has_permission", {
        p_permission: "cms.write",
        p_event_id: logo.event_id,
      }, bearer);
    if (!canWrite) return new Response(null, { status: 403 });
    const result = await processLogo(logo, {
      async download(path) {
        const response = await fetch(
          new URL(
            `/storage/v1/object/authenticated/sponsor-originals/${path}`,
            db.url,
          ),
          {
            headers: { apikey: db.key, Authorization: `Bearer ${db.key}` },
            redirect: "error",
            signal: AbortSignal.timeout(10000),
          },
        );
        if (!response.ok) throw new Error("download_failed");
        return {
          data: await bytes(response, 10485760),
          mime: response.headers.get("content-type") ?? "",
        };
      },
      rasterize,
      async upload(path, data) {
        const response = await fetch(
          new URL(`/storage/v1/object/sponsor-public/${path}`, db.url),
          {
            method: "POST",
            headers: {
              apikey: db.key,
              Authorization: `Bearer ${db.key}`,
              "Content-Type": "image/png",
              "Cache-Control": "max-age=31536000",
            },
            body: data,
            redirect: "error",
            signal: AbortSignal.timeout(15000),
          },
        );
        // Upsert är avstängt. Vid retry verifieras den befintliga filens bytes före metadata.
        if (!response.ok) {
          const existing = await fetch(
            new URL(
              `/storage/v1/object/authenticated/sponsor-public/${path}`,
              db.url,
            ),
            {
              headers: { apikey: db.key, Authorization: `Bearer ${db.key}` },
              redirect: "error",
              signal: AbortSignal.timeout(10000),
            },
          );
          if (!existing.ok) throw new Error("upload_failed");
          const { sha256 } = await import("../_shared/http.ts");
          if (
            await sha256(await bytes(existing, 1048576)) !== await sha256(data)
          ) throw new Error("immutable_conflict");
        }
      },
      async save(id, metadata) {
        const saved = await db.request<{ id: string }[]>(
          `/rest/v1/sponsor_logo_versions?id=eq.${id}&status=eq.draft&public_path=is.null`,
          {
            method: "PATCH",
            headers: { Prefer: "return=representation" },
            body: JSON.stringify(metadata),
          },
          "sponsor",
        );
        if (!saved.length) throw new Error("metadata_conflict");
      },
    });
    return Response.json(result, { headers: { "Cache-Control": "no-store" } });
  } catch {
    return Response.json({ error: "Logotypen kunde inte bearbetas" }, {
      status: 422,
    });
  }
}, env("APP_ORIGINS").split(",").map((s) => s.trim())));
