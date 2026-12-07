# Pretix-webhook

Webhooken verifierar HMAC-SHA256 över tidsstämpeln i decimalform, en punkt
och de oförändrade byte som finns i HTTP-kroppen. Sätt
`x-pretix-timestamp` till Unix-tid i sekunder och `x-pretix-signature` till
`sha256=<64 hextecken>`. Tidsstämpeln får avvika högst fem minuter.
Funktionen läser `PRETIX_WEBHOOK_SECRET` från körmiljön. Använd en slumpmässig hemlighet
på minst 32 byte. Supabase tillför
`SUPABASE_URL` och `SUPABASE_SERVICE_ROLE_KEY`.

Om Pretix-versionen endast stöder Basic Auth autentiserar en betrodd
proxy Pretix över HTTPS, tar bort inkommande signaturhuvuden och signerar
de ursprungliga byten med samma miljöhemlighet innan den vidarebefordrar
anropet. Konfigurera en funktionsspecifik väg genom gatewayens
JWT-kontroll. För egen drift med en global JWT-kontroll kan den betrodda
proxyn tillföra en JWT som gatewayen godtar. HMAC kontrolleras även då.
Det lokala `supabase/config.toml` behöver en motsvarande
funktionsspecifik inställning vid lokal körning genom en JWT-gateway.

Databasgränssnittet är `ticketing.integration_ingest_pretix_webhook`.
Det tar emot tillåtna signalmetadata och lägger vid behov in jobbet i
samma transaktion. Aktivera respektive organizer- och event-slug i
`ticketing.pretix_events`. Okända event eller åtgärder får 202.
Ogiltig signatur får 401. Tillfälligt lagringsfel får 503 så att
avsändaren kan försöka igen.

## Worker-kontrakt

- Ta jobb med `integration_claim_jobs` och kvittera med aktuell
  `lease_token` via `integration_finish_job`. Använd ett kort fel-ID i
  `p_error_code`. Logga HTTP-status i `integration_log`. För 429, skicka
  väntetiden som `p_retry_after` och pausa anropsbudgeten via
  `take_api_tokens`.
- Hämta Pretix-data före skrivning. Skicka hela normaliserade listor till
  `pretix_apply_catalog`, `pretix_apply_quotas` och `pretix_apply_vouchers`.
  Använd källans observationstid eller tidpunkten före hämtningen
  som `p_captured_at`. Anropa `integration_schedule_jobs` återkommande
  för att lägga in periodiska jobb. Spara pollingens vattenmärke och backfillens sida med
  `integration_checkpoint` när sidans ordrar har applicerats.
  Logga `poll.changed` när polling hittar en ändring, så att hälsokollen kan
  upptäcka uteblivna webhooks.
- `pretix_apply_order` tar orderns `pretix_last_modified`, dess kompletta
  positionslista och ekonomiska sammanfattningar. Skicka `answers` per
  position med stabila frågeidentifierare. Ange varje produkts lokala
  roll och konfigurerad samtyckestext i `ticket_display_settings` före
  ordersynk. Sätt `anonymized: true` i den normaliserade ordern när Pretix
  uttryckligen har anonymiserat den. Om hela ordern besvaras med 404 används
  `pretix_tombstone_order` med hämtningens observationstid.
- `pretix_apply_checkins` ersätter hela check-in-listan för positionen.
  Synka ordern först om positionen saknas. Vid lika klockslag på en
  position får utpassering företräde. Skicka statistik från en källa som
  exkluderar testordrar till `pretix_apply_checkin_stats`.
- `integration_health_alerts` öppnar och löser larm. Avsändaren uppdaterar
  `last_sent_at` efter leverans. `integration_purge_history` gallrar
  drifthistorik. `pretix_purge_pii` arbetar i batcher efter angiven
  gallringsgräns. Truckbildernas databasreferenser tas bort vid
  anonymisering. Gallring av själva filerna behöver samordnas med
  bildlagringen.

Kör lokala tester utan Deno eller nätverksanrop med
`node --disable-warning=ExperimentalWarning --test supabase/functions/truckmeet-pretix-webhook/webhook.test.ts`
från repots rot.
