# AGENTS.md – Åseda Truckmeet

Gemensam instruktionsfil för Claude Code och Codex-agenter. `CLAUDE.md` pekar hit.

## Mål och beslutad arkitektur
Två produkter, ett gemensamt backend:
- **Hemsidan** (asedatruckmeet.se, detta repo): publik sajt, biljetter, truckprofiler. Ska vara ren läsyta mot data.
- **Appen** (personal.asedatruckmeet.se, repo `oscarlindahlvibo/barorder`, lokalt `../barorder`): personalens app (bar, lager, kök, schema, personalliggare) och den **enda administrationen** av hela evenemanget och hemsidan (planering, schema, sponsorer, artister, program, nyheter, truckar, karta, biljetter/ordrar, inställningar).
- Admin-sidorna i detta repo (`/admin/*`) är en tillfällig Bolt-version och ska flyttas till appen och sedan tas bort här.
- Målet för admin är ett riktigt eventsystem, inte ett enkelt CMS: roller och behörigheter, publicera/utkast, versionshistorik och audit log, planering med uppgifter/ansvariga/budget, bemanning, sponsoravtal och leveranser, kommunikation.

## Aktiv stack (detta repo)
- Vite + React 19 + TypeScript + Tailwind, statisk SPA → `dist/`. Kod i `src/`, alias `@/` = `src/`.
- Backend: delad Supabase, schema `truckmeet`, migrationer i `supabase/migrations/` (append-only, nytt tidsstämplat filnamn per ändring, ändra aldrig applicerade filer).
- Edge Functions ska heta `truckmeet-*` i `supabase/functions/`.
- Pretix = source of truth för biljetter/betalningar/check-in. Pretix-token får aldrig nå webbläsaren.
- Den gamla Next/Prisma-koden är borttagen (finns i git-historiken före commit "Remove legacy Next/Prisma code"). Bygg inte om den.

## Kommandon
`npm ci` · `npm run dev` · `npm run typecheck` · `npm run lint` · `npm run build`
Alla tre (typecheck, lint, build) ska vara gröna före commit.

## Regler
- Auktorisering sker i RLS/Edge Functions, aldrig bara i klienten. `isAdmin` i `src/lib/auth.tsx` är UI-logik.
- Inga secrets i repot eller i `VITE_*`. Endast anon-nyckel i frontend.
- Svenska i UI-texter. Små, fokuserade commits. Rör inte filer utanför din uppgift.
- Skriv inte direkt till `main` vid parallellt arbete: en branch per uppgift.

## Kända risker / TODO (prioritetsordning)
1. `.env.production` har `VITE_ALLOW_ADMIN_SIGNUP=true` och `isAdmin` blir true för alla då. Stäng, verifiera RLS och `claim_first_admin()`.
2. `src/lib/prettix.ts` anropar edge function `pretix-shop` som inte finns i repot.
3. Dokumentationen (`SECURITY.md`, `PRETIX.md`, `APP_API.md`, `BACKUP.md`) beskriver delvis den gamla stacken och behöver skrivas om.
4. Ingen testsvit för `src/`. Bundle 700 kB utan code-splitting.

## barorder (personalsystemet) – läget
Vite/React 18 + Supabase + Capacitor (iOS/Android) + web push. 19 migrationer.
Tabeller: users, locations, products, restock_requests(+items), kitchen_orders, schedule_entries,
schedule_positions, schedule_people, staff_ledger_entries, planning_tasks, shopping_items,
admin_chat_messages, push_subscriptions, native_push_tokens.
**Säkerhetsproblem:** egen inloggning med PIN/lösenord i tabellen `users`, osaltad SHA-256 i klienten
(`src/lib/auth.ts`), jämförelse i webbläsaren. Ska ersättas med Supabase Auth + RLS vid sammanslagningen.

## Föreslagen plan
1. Härda: stäng admin-signup, granska RLS, skriv om dokumentation.
2. Gemensam inloggning: Supabase Auth + rollmodell (se `git show HEAD~:lib/domain-rules.mjs` för tidigare rollidé).
3. Sponsorer: admin-granskning (`AdminSponsorsPage`), kategorier/nivåer, logotyper, publicering.
4. Planering/schema: flytta `schedule_*` och `planning_*` från barorder till `truckmeet`-schemat och bygg admin-vyer.
5. Bar/lager/kök-flödet och personalliggare som egen modul bakom samma auth.
6. Pretix edge functions, trucks/Mina sidor, röstning, karta.
7. Tester, CI och deploy-skript.
