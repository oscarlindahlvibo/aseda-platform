import type { Supabase } from "../_shared/supabase.ts";
import type { Session } from "./handler.ts";
export async function shadowSession(
  db: Supabase,
  person: { person_id: string; profile_id: string },
  now = Date.now,
): Promise<Session> {
  const email = `${person.person_id}@staff.invalid`;
  const user = await db.request<
    {
      id: string;
      email: string;
      app_metadata: { kind: string };
      banned_until?: string;
    }
  >(`/auth/v1/admin/users/${person.profile_id}`);
  if (
    user.id !== person.profile_id || user.email !== email ||
    user.app_metadata.kind !== "staff" ||
    (user.banned_until && Date.parse(user.banned_until) > now())
  ) throw new Error("invalid_shadow");
  const link = await db.request<{ hashed_token: string; id: string }>(
    "/auth/v1/admin/generate_link",
    {
      method: "POST",
      body: JSON.stringify({ type: "magiclink", email }),
    },
  );
  if (link.id !== person.profile_id || !link.hashed_token) {
    throw new Error("invalid_link");
  }
  const session = await db.request<
    Partial<Session> & { expires_in?: number; user: { id: string } }
  >("/auth/v1/verify", {
    method: "POST",
    body: JSON.stringify({ token_hash: link.hashed_token, type: "email" }),
  });
  const expiresAt = session.expires_at ??
    (typeof session.expires_in === "number"
      ? Math.floor(now() / 1000) + session.expires_in
      : NaN);
  if (
    session.user.id !== person.profile_id || !session.access_token ||
    !session.refresh_token || !Number.isSafeInteger(expiresAt) ||
    expiresAt <= Math.floor(now() / 1000)
  ) throw new Error("invalid_session");
  return {
    access_token: session.access_token,
    refresh_token: session.refresh_token,
    expires_at: expiresAt,
  };
}
