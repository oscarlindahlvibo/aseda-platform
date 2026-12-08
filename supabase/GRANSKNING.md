# Integrationsgranskning av databasen

Migrationerna `202612080000`–`202612080300` kördes i filnamnsordning på
en tom PGlite-databas. Rättelserna ligger i den separata migrationen
`202612080400_module_integration.sql`.

## Rättat

- Biljetttakets trigger räknar nu alla godkända tilldelningar. RLS på
  `ticketing.ticket_grant_limits` kontrollerar fortfarande vem som får
  ändra taket för respektive event. Triggern har fast `search_path` och
  kan endast nås via triggern för klientrollerna. Ett regressionstest
  visar att taket skyddas även för en roll med `ticketing.write` och
  utan `ticketing.read`.
- 21 främmande nycklar fick fullständiga B-trädsprefix på den refererande
  sidan. Urvalet prioriterar kaskader från event och konton samt tabeller
  med växande historik eller transaktionsdata. Orderpositionernas index
  börjar fortfarande med `order_id` och täcker nu hela den sammansatta
  nyckeln.

## Kontrollerat

- Namn och beroenden. Alla fyra ursprungliga migrationer laddas i samma
  databas. Ersättningen av `pub.sponsors` behåller vygränssnittet och
  dess anonyma läsrätt. Staffmodulen stänger den provisoriska
  `staff.ledger_entries` för klienter när `staff.attendance_events` tar över.
- RLS och grants. Efter integrationen har alla 103 bastabeller i
  projektschemana RLS. De åtta vyerna med `anon`-läsrätt ligger i `pub`.
  Grundsviten kontrollerar också tabell- och kolumngrants för `anon`.
  De privata arbetstabellerna nås av betrodda funktioner eller avsedda
  tjänsteoperationer. Modultesterna kör bland annat sponsorns filmetadata
  och Pretix-synken som `service_role`. Genomgången visade ingen
  ytterligare bekräftad saknad grant för de testade arbetsflödena.
- Funktioner. Alla 94 funktioner har explicit tom `search_path`.
  `anon` har ingen `EXECUTE` på dem. De privilegierade
  klientfunktionerna kontrollerar anroparens identitet, ägarskap eller
  eventbehörighet. Underhållsfunktioner som körs utan användaridentitet
  avgränsas med `EXECUTE`-grants. Interna trigger- och RLS-hjälpare
  använder tabellernas regler eller kontrollerar event och ägarskap.
  `core.current_event_id()` är ett avsiktligt undantag från
  eventbehörighetskontrollen och returnerar ID:t för aktuellt event till
  inloggade för att stödja flera tabellers standardvärden.

## Kvar att bedöma

- Ticketing använder typen `sponsor_agreement` och ett externt
  motparts-ID. När flödet byggs ihop med CRM behöver det säkerställas att
  avtalet hör till samma event och att biljetttaket hämtas från avtalets
  villkor. Ingen FK binder de två modulerna i dag.
- `service_role` har explicita läsgrants för biljett- och truckvyerna
  samt bara de sponsoroperationer som filprocessen använder. Behov av
  tjänsteåtkomst till övriga vyer, CRM och bemanning avgörs av respektive
  serverflöde.
- 79 FK:er saknar ett giltigt B-trädsindex utan predikat där de
  inledande nyckelkolumnerna täcker hela FK:n. Ett användbart index kan redan finnas
  på en del av nyckeln. Exempelvis är `truck.trucks.position_id` unikt,
  och `ticketing.integration_webhook_events.job_id` har ett partiellt
  index för värden som inte är null. Övriga indexbeslut kan tas utifrån
  förväntad datavolym och uppmätta planer för radering eller uppdatering
  av refererade rader. Inventeringen nedan anger de refererande kolumnerna.
- Lokal Supabase med riktig pgTAP, Auth, Storage, PostgREST och
  Realtime behöver verifieras i en separat körning. PGlite-körningen
  använder stubbar för deras databasgränssnitt.

### Kvarvarande FK-prefix

| Tabell | FK-kolumner per nyckel |
| --- | --- |
| `bar.kitchen_orders` | `created_by` |
| `bar.requests` | `created_by` · `handled_by` · `location_id` |
| `cms.news_articles` | `created_by` · `image_id` |
| `cms.sponsor_versions` | `created_by` · `event_id, sponsorship_id, dark_logo_version_id` · `event_id, sponsorship_id` · `event_id, sponsorship_id, logo_version_id` · `reviewed_by` · `submitted_by` |
| `core.devices` | `created_by` · `event_id` · `location_id` |
| `core.files` | `created_by` · `event_id` |
| `core.locations` | `parent_id` |
| `core.persons` | `organization_id` |
| `core.role_assignments` | `granted_by` |
| `core.role_permissions` | `permission_key` |
| `sponsor.agreements` | `event_id, deal_id` · `event_id, deal_id, offer_id` |
| `sponsor.benefit_catalog` | `deliverable_type_key` |
| `sponsor.deal_deliverables` | `approved_by` · `event_id, deal_id` · `type_key` |
| `sponsor.deal_items` | `benefit_key` · `event_id, placement_slot_id` |
| `sponsor.deal_stage_history` | `changed_by` |
| `sponsor.deliverable_templates` | `event_id, package_id` · `type_key` |
| `sponsor.import_batches` | `event_id` |
| `sponsor.invoice_lines` | `event_id, invoice_id` |
| `sponsor.invoices` | `event_id, deal_id` |
| `sponsor.lead_tips` | `event_id` · `submitted_by` |
| `sponsor.offers` | `accepted_by` · `event_id, terms_version_id` |
| `sponsor.package_benefits` | `benefit_key` · `event_id, package_id` |
| `sponsor.package_placements` | `event_id, package_id` |
| `sponsor.packages` | `event_id, tier_id` |
| `sponsor.payments` | `event_id, invoice_id` |
| `sponsor.placement_slots` | `event_id, placement_id` |
| `sponsor.placements` | `location_id` |
| `sponsor.sponsor_activities` | `actor_id` |
| `sponsor.sponsor_companies` | `organization_id` · `relationship_owner_id` |
| `sponsor.sponsor_deals` | `event_id, company_id, contact_id` · `event_id, lead_source_id` · `event_id, package_id` · `owner_id` |
| `sponsor.sponsor_tasks` | `event_id, deal_id` · `owner_id` |
| `sponsor.sponsorships` | `contact_person_id` · `event_id, deal_id` · `logo_id` · `organization_id` · `tier_id` |
| `staff.ledger_entries` | `device_id` · `location_id` · `person_id` · `recorded_by` |
| `staff.schedule_publications` | `published_by` |
| `staff.shift_skill_requirements` | `event_id, skill_id` |
| `staff.shifts` | `event_id, position_id` · `event_id, site_id` |
| `staff.staff_members` | `event_id, primary_team_id` |
| `staff.staff_positions` | `event_id, team_id` |
| `staff.staff_skills` | `event_id, skill_id` |
| `ticketing.admin_actions` | `actor_user_id` |
| `ticketing.integration_webhook_events` | `job_id` |
| `ticketing.pretix_checkins` | `position_id, pretix_event_id` |
| `ticketing.ticket_grants` | `approved_by` · `requested_by` |
| `truck.truck_moderation_log` | `actor_user_id` |
| `truck.trucks` | `moderated_by` · `position_id, pretix_event_id` |
