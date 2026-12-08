import { equal, rejects } from "../_shared/test.ts";
import { Supabase } from "../_shared/supabase.ts";
import { shadowSession } from "./session.ts";
const person = { person_id: "person", profile_id: "profile" };
const user = {
  id: "profile",
  email: "person@staff.invalid",
  app_metadata: { kind: "staff" },
};
Deno.test("Auth: magiclink verifieras på servern, expires_in normaliseras, hemlig länk lämnas aldrig ut", async () => {
  const calls: string[] = [];
  const db = new Supabase(
    "https://supabase.invalid",
    "test-service",
    (url, init) => {
      const path = new URL(String(url)).pathname;
      calls.push(path);
      if (path.includes("/users/")) return Promise.resolve(Response.json(user));
      if (path.endsWith("generate_link")) {
        equal(JSON.parse(String(init?.body)), {
          type: "magiclink",
          email: user.email,
        });
        return Promise.resolve(
          Response.json({
            id: "profile",
            hashed_token: "secret-hash",
            action_link: "secret-link",
          }),
        );
      }
      equal(JSON.parse(String(init?.body)), {
        type: "email",
        token_hash: "secret-hash",
      });
      return Promise.resolve(
        Response.json({
          user: { id: "profile" },
          access_token: "access",
          refresh_token: "refresh",
          expires_in: 3600,
        }),
      );
    },
  );
  equal(await shadowSession(db, person, () => 100000), {
    access_token: "access",
    refresh_token: "refresh",
    expires_at: 3700,
  });
  equal(calls, [
    "/auth/v1/admin/users/profile",
    "/auth/v1/admin/generate_link",
    "/auth/v1/verify",
  ]);
});
Deno.test("Auth: annan kontotyp/adress, ban och felaktigt genererat användar-ID stoppar session", async () => {
  for (
    const candidate of [{ ...user, email: "other@staff.invalid" }, {
      ...user,
      app_metadata: { kind: "admin" },
    }, { ...user, banned_until: "2099-01-01T00:00:00Z" }]
  ) {
    let calls = 0;
    const db = new Supabase("https://supabase.invalid", "test-service", () => {
      calls++;
      return Promise.resolve(Response.json(candidate));
    });
    await rejects(() => shadowSession(db, person));
    equal(calls, 1);
  }
  const db = new Supabase(
    "https://supabase.invalid",
    "test-service",
    (url) =>
      Promise.resolve(Response.json(
        String(url).includes("/users/")
          ? user
          : { id: "wrong", hashed_token: "hash" },
      )),
  );
  await rejects(() => shadowSession(db, person));
});
