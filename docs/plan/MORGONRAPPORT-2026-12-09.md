# Morgonrapport 2026-12-09

Nattens arbete: tre Codex-konton körde 15 uppdrag i rad (backend, Manager, sajt), allt granskat och verifierat av mig i rena kopior. **Inget är mergat, pushat till main i produkt-repona eller körts mot riktiga databaser/servrar.** Produktionsstacken (supabase-aseda), admin.asedatruckmeet.se och asedatruckmeet.se är orörda.

## Klart i kod (verifierat lokalt)

| Del | Läge | Verifiering |
| --- | --- | --- |
| aseda-platform (`aseda-p1`, `c1/p0-contracts-outbox`) | Ren backend: 40 migrationer, outbox, kontrakt, truckportal, Mina sidor-RPC, notiser, planering, personalapp-RPC, sponsor-CRM, rollover, roller/inbjudan, funktionärer, biljetter/check-in, program/karta/CMS, ekonomi/kommunikation, säkerhet/GDPR/backup, observability, stagingskript. Frontend borttagen. | 37 DB-sviter, 1527 kontroller (48 migrationer), upgrade- och idempotenstester |
| asedatruckmeet (`aseda-web3`, `c3/p0-frontend-import`) | Fristående sajt: publika sidor via `pub`, truckportal, funktionärsanmälan, Mina sidor, PWA, deploy-skript, E2E-svit, härdning, UAT | 168 tester, lint, build, axe, läckagetest |
| barorder (`barorder-c2`, `c2/p0-designsystem-bar`) | Truckmeet Manager: ledningscentral, planering, sponsor-CRM, program/karta/CMS-admin, ekonomi/dokument/utskick/roller, incheckning/personalliggare, personalapp med PIN och offline-kö, Capacitor-dokumentation | 247 tester, typecheck, lint, build |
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
