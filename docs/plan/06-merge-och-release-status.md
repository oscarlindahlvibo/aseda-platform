# 06 – Merge- och release-status

Uppdaterad 2026-12-09 02:40 (nattkörning). Alla leveranser nedan är verifierade i rena kopior (`git archive`, `npm ci`, typecheck/lint/test/build, PGlite-svit) men **inte** körda mot någon riktig stack. Ingenting är mergat eller pushat till main än.

## Branches

| Repo | Worktree / branch | Läge | Verifierat |
| --- | --- | --- | --- |
| aseda-platform | `aseda-p1` / `c1/p0-contracts-outbox` (32 commits) | Kontrakt för 9+ scheman, outbox, Barorder-data/migrering, truck-portal, notiser, planering, personalapp-RPC, sponsor-CRM-stöd, rollover, roller/inbjudan, funktionärer, biljetter/check-in, staging-skript, program/karta/CMS, ekonomi/kommunikation, säkerhet/GDPR/backup, observability | 26 DB-sviter / 1279 kontroller |
| asedatruckmeet | `aseda-web3` / `c3/p0-frontend-import` (30 commits) | Frontend importerad, publika sidor mot `pub`, truckportal, Mina sidor, funktionärsanmälan, deltagarupplevelse/PWA, deploy-skript, E2E, härdning | 139 tester, lint, build |
| barorder | `barorder-c2` / `c2/p0-designsystem-bar` (17 commits) | Designsystem, ledningscentral, planering, PIN/personalapp, sponsor-CRM, program/karta/CMS-admin, ekonomi/dokument/utskick/roller, incheckning/personalliggare | 214 tester, typecheck, build |

## Mergeordning (kräver ditt godkännande)

1. **asedatruckmeet** – PR `c3/p0-frontend-import` → main. Sajten är fristående och läser bara `pub`.
2. **aseda-platform** – migrationer + kontrakt (PR), därefter slutstädning (c1-k) som tar bort frontend. Första applicering sker på **staging** (`aseda-stg`), aldrig direkt i produktionsstacken.
3. **barorder** – PR `c2/p0-designsystem-bar` → `integration`/main efter att backend finns på staging och Manager verifierats mot den.
4. Produktion: migrationer appliceras med dry-run först, efter backup (se `docs/ops/backup-restore.md`), därefter cutover enligt `docs/migration/cutover-runbook.md`.

## Vad som INTE är verifierat (kräver staging)

- Riktig Supabase Auth/PostgREST/Storage/Realtime med migrationerna.
- Pretix-flöde (organizer, token, webhook-proxy, worker) – blockerat av ägaråtgärd.
- Logotypspipeline (wasm i edge-runtime), mejlutskick (SMTP), push.
- E2E-sviten (Playwright) – kräver staging-URL.
- Hela användarflödena VF1–VF13 end-to-end.

## Ägarbeslut och åtgärder som blockerar

1. Skapa Pretix-organizer "Åseda Truckmeet" + 2027-event + read-only-token (`PRETIX_TOKEN_READ`).
2. SMTP-leverantör/avsändaradress för utskick.
3. Moms/fakturering för sponsoravtal (vouchers och fakturarader är parkerade).
4. Paketpriser och mål för sponsorer 2027.
5. Vilka roller kräver MFA (rekommendation: bara super_admin).
6. Juridik: personalliggare, moms på sponsring, GDPR/registerförteckning.
7. Eventtider 2027 (portar/dagar).
8. När asedatruckmeet.se / personal.asedatruckmeet.se ska växla till nya builds.

## Nästa steg (Claude)

- Bygg upp stagingstacken på servern från `scripts/staging` när c1-j-skripten är granskade; applicera migrationerna där; kör hela E2E.
- Åtgärda fynd, därefter merge enligt ordningen ovan.

## Läge 2026-12-09 03:05

- c1-k klar: plattformen har ingen produktionsfrontend kvar (26 sviter / 1279 kontroller gröna, README omskriven).
- c2-j klar: Realtime-hårdning, mobilbygge-dokumentation, avvecklingslista (217 Manager-tester).
- c3-i klar: stabilare tester, Lighthouse/acceptanslista (142 webbtester).
- Pågår: korsgranskning (C1 granskar klienterna, C2 granskar plattformen, C3 granskar publik exponering; rapporter i `docs/reviews/`) och torrkörning av Barorder-migreringen i full volym (`docs/migration/dry-run-report.md`).

## Läge 2026-12-09 03:40 – korsgranskning klar

Rapporter: `docs/reviews/*` i respektive worktree (platform-granskar-klienter, manager-granskar-platform, web-granskar-exponering). Viktigaste fynd (alla "hög"):
- Webben: publik statusvy saknades för anmälningsflödena; CMS-preview anropade inte levererat kontrakt; äldre klientkod mot borttaget truckmeet-kontrakt.
- Manager: TOTP-hemlighet i localStorage; ansvariglistan kringgick avtalat urval; biljettkoder kvar på delade enheter.
- Plattformen: `pub.news` saknade eventfilter (läcker utkastevent); sponsorlogotyper låg i publik bucket före godkännande; roll-migrering skrev över egna MFA-roller; migrering kraschade vid dubbla leverantörer; planner kunde inte publicera schema; tilldelad funktionär fick tom uppgiftslista; utkastevent saknades i väljaren.
- Torrkörning Barorder-migrering (full volym, PGlite): grönt, idempotent, fel stoppar med rollback. Produktionscutover ej godkänd (kräver verklig exportkopia och staging).

Åtgärdsrunda c1-n / c2-l / c3-k är startad 03:30.

## Läge 2026-12-09 04:05 – åtgärdsrunda klar

Alla hög-fynd från korsgranskningen är åtgärdade och testade: plattformen 40 migrationer / 30 sviter / 1377 kontroller, Manager 235 tester, sajten 163 tester (rena kopior). Kvar enligt `answers-2026-12-09-atgarder.md`: medelfynd, moms/voucher (ägarbeslut).
Pågår: staging-installationsskript `ops/aseda-stg/install.sh` anpassat till serverns verkliga miljö (Compose 2.39.2, Envoy-bas, lediga portar 6800–6802/65432–65433, katalog ~/aseda-stg), UAT-checklistor `docs/UAT_MANAGER.md` och `docs/UAT_SAJT.md`, regressionsgranskning av åtgärdsrundan.
Nästa steg som kräver beslut/OK: kör staging-installationen på servern (ingen påverkan på produktionsstacken), DNS + certifikat för api-stg/stg/personal-stg.
