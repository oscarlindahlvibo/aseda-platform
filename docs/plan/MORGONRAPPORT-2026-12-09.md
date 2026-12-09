# Morgonrapport 2026-12-09

Nattens arbete: tre Codex-konton körde 15 uppdrag i rad (backend, Manager, sajt), allt granskat och verifierat av mig i rena kopior. **Inget är mergat, pushat till main i produkt-repona eller körts mot riktiga databaser/servrar.** Produktionsstacken (supabase-aseda), admin.asedatruckmeet.se och asedatruckmeet.se är orörda.

## Klart i kod (verifierat lokalt)

| Del | Läge | Verifiering |
| --- | --- | --- |
| aseda-platform (`aseda-p1`, `c1/p0-contracts-outbox`) | Ren backend: 40 migrationer, outbox, kontrakt, truckportal, Mina sidor-RPC, notiser, planering, personalapp-RPC, sponsor-CRM, rollover, roller/inbjudan, funktionärer, biljetter/check-in, program/karta/CMS, ekonomi/kommunikation, säkerhet/GDPR/backup, observability, stagingskript. Frontend borttagen. | 38 DB-sviter, 1563 kontroller (49 migrationer), upgrade- och idempotenstester |
| asedatruckmeet (`aseda-web3`, `c3/p0-frontend-import`) | Fristående sajt: publika sidor via `pub`, truckportal, funktionärsanmälan, Mina sidor, PWA, deploy-skript, E2E-svit, härdning, UAT | 189 tester, lint, build, axe, läckagetest |
| barorder (`barorder-c2`, `c2/p0-designsystem-bar`) | Truckmeet Manager: ledningscentral, planering, sponsor-CRM, program/karta/CMS-admin, ekonomi/dokument/utskick/roller, incheckning/personalliggare, personalapp med PIN och offline-kö, Capacitor-dokumentation | 271 tester, typecheck, lint, build |
| Barorder-migrering | Skript + fixtur i full volym, idempotent, fel ger rollback | torrkörningsrapport `docs/migration/dry-run-report.md` |

Korsgranskning gjordes (rapporter i `docs/reviews/`): alla "hög"-fynd åtgärdade, bl.a. läckage av utkastevent i `pub.news`, sponsorlogotyper i publik bucket före godkännande, TOTP-hemlighet i localStorage, MFA-roller överskrivna av migrering, planner kunde inte publicera schema.

## Ej verifierat (kräver riktig stack)

Supabase Auth/PostgREST/Storage/Realtime med migrationerna, Pretix-flödet, logotypspipeline (wasm), SMTP, push, E2E mot staging, alla användarflöden i verklig miljö, Barorder-cutover med verklig exportkopia.

## Ägarbeslut / åtgärder (blockerar)

1. **OK att installera staging** på vibo-server (`~/aseda-stg`, egna portar 6800–6802/65432–65433, rör inte produktion): `sh ~/Claude\ Code/Asedatruckmeet/aseda-stg-run.sh --go` när du vill. DNS + certifikat för `api-stg.`, `stg.`, `personal-stg.asedatruckmeet.se` behövs därefter.
2. Pretix: skapa organizer "Åseda Truckmeet" + eventet 2027 + read-only-token (`PRETIX_TOKEN_READ`).
3. SMTP-leverantör och avsändaradress.
4. Moms/fakturering för sponsoravtal (voucher/fakturarader parkerade).
5. Paketpriser/mål för sponsorer 2027.
6. Vilka roller kräver MFA (rekommendation: bara super_admin).
7. Juridik: personalliggare, moms på sponsring, GDPR/registerförteckning (underlag i `docs/security/gdpr.md`).
8. Eventtider 2027.
9. Tidpunkt för byte av asedatruckmeet.se / personal.asedatruckmeet.se till nya builds.
10. Granska texter: `docs/INNEHALL_ATT_GRANSKA.md` i sajten (när klar).

## Nästa steg i prioritetsordning

1. Du ger OK → jag kör staging-installationen, applicerar migrationerna, seedar, kör E2E och UAT-flöden (`docs/UAT_MANAGER.md`, `docs/UAT_SAJT.md`) och åtgärdar fynd.
2. Mergeordning: sajt → plattform → Manager (se `06-merge-och-release-status.md`).
3. Produktionsmigrering (dry-run, backup, applicering), Barorder-cutover enligt runbook.
4. Pretix och e-post kopplas, sponsor-2027-flödet körs end-to-end.
5. Fortsatt hårdning, rollover, innehåll.

## Tillägg 05:25

Tre granskningsrundor gjorda (plattformen→klienter, Manager→plattform, sajt→publik exponering, Manager→drift/runbooks, sajt→Manager). Tredje rundans hög-fynd (PIN från mobil nekas av Edge-origins, seed saknar PIN-/skärmidentiteter, import- och skrivstoppsprocedur i cutover, CMS/program/karta kunde publicera tomt eller på fel tid) åtgärdas i pågående runda c1-q / c2-p / c3-o. Releasebeslut enligt driftgranskningen: **no-go för produktionscutover** tills stagingrepetition är genomförd.

## SLUTSTATUS 2026-12-09 06:15

Alla uppdrag i nattens körning är klara och verifierade i rena kopior: plattformen 38 sviter / 1563 kontroller (49 migrationer), Manager 271 tester (+13 staging-tester som hoppas över utan miljö), sajten 189 tester. Känd instabilitet: webbens `publicPages.test.tsx` kan time-outa vid kraftig parallell last men går 3/3 ensam.

Tillkommit sista rundan: `scripts/staging-e2e/` (plattform; körbart mot staging, exit ≠ 0 vid fel; utan konfiguration stoppar det med tydligt fel), Playwright-sviter för Manager och sajt (`docs/E2E_STAGING.md`), uppdaterade UAT-dokument, runbooks i `docs/ops/`, sponsorns privata sida (backend + frontend bakom kontrakt).

**Allt är fortfarande ostartat mot riktig stack.** Först när staging är installerad och E2E-skripten körts kan något kallas verifierat i drift.

### Vad som behövs av dig, i ordning

1. **OK till staging** – `sh ~/Claude\ Code/Asedatruckmeet/aseda-stg-run.sh` (torrkörning) och sedan `--go`. Installerar `~/aseda-stg` på vibo-server; rör inte produktionen. Därefter DNS/certifikat för `api-stg.`, `stg.`, `personal-stg.asedatruckmeet.se` (jag kör DNS via HostUp, du kör nginx/certbot-skript).
2. **Pretix**: organizer "Åseda Truckmeet", 2027-event, read-only-token.
3. **Beslut**: SMTP-leverantör, moms/fakturering sponsoravtal, paketpriser 2027, MFA-roller, eventtider 2027, juridik (personalliggare, moms sponsring, GDPR), datum för byte av publika sajter.
4. Granska texter i sajtens `docs/INNEHALL_ATT_GRANSKA.md`.
5. Merge enligt `06-merge-och-release-status.md` (sajt → plattform → Manager) efter staging-körning; produktionscutover av Barorder är **no-go** tills stagingrepetition genomförts.
