# Publik webbdata

Hemsidan läser publicerat innehåll via Supabase PostgREST. `src/lib/pub.ts` använder `.schema('pub')` för samtliga databasläsningar. PostgREST behöver exponera `pub` och databasens migrationer tilldelar läsrätt på vyerna till `anon`. Åtkomst till bastabeller styrs i backend med RLS och `core.has_permission`.

| Publik vy | Användning |
| --- | --- |
| `pub.events` | `is_current` väljer aktuell upplaga. Startsidan använder eventets datum och nedräkning till start. Väntesidan använder `tickets_release_at`. |
| `pub.news` | Listan visar aktuell upplagas nyheter samt globala nyheter med `event_id = null`. Detaljsidan behåller befintliga id-länkar. Brödtexten visas som vanlig text från en JSON-sträng eller ett objekt med fältet `text`. |
| `pub.sponsors`, `pub.sponsor_logos` | Sponsorer grupperas efter `tier_slug` med namn och ordning från vyn. Logotypens `public_path` slås upp mot den publika Storage-bucketen `sponsor-public`. Endast den ordinarie logotypen används på kortens ljusa bakgrund. |
| `pub.ticket_products` | Visar pris, varianter, försäljningsstatus, eventuella kvar-antal och släpptid. Vyn innehåller samma statusfält som `pub.ticket_availability`, så ett anrop räcker. |
| `pub.trucks` | Listan visar aktuell upplagas publicerade profiler. Detaljsidan använder samma vy och visar huvudbilden när den finns. Databasen avgör godkännande, publicering och samtycke. |

Bygget behöver `VITE_SUPABASE_URL` och `VITE_SUPABASE_ANON_KEY`. Utan konfiguration visas tomtillstånd. Tomma svar använder inga demoartiklar, sponsorspeglar eller biljettpriser. Program, artister, besöksinformation, FAQ, karta och galleri väntar på publika vyer. Nyhetsbilder väntar på en publik bildadress för `pub.news.image_id` och lastbilsröstning på ett nytt publikt flöde. Tillfällig administration och inloggade Mina sidor tillhör det äldre flödet.

## Biljettköp

Sätt `VITE_PRETIX_SHOP_URL` till den publika HTTPS-adressen för Pretix-eventet, exempelvis `https://tickets.example.org/arrangor/event/`. Widgeten laddar Pretix svenska widgetskript och stilblad från `/widget/` på samma värd. Besökaren kan alltid öppna den direkta länken när en giltig shopadress finns. Om miljövariabeln saknas kan biljettvyns `shop_url` ge en direktlänk.

Biljettvyn läses om var 20:e sekund medan biljettsidan är öppen. Lagerstatus äldre än två minuter ersätts av en hänvisning till aktuell tillgänglighet i Pretix. Nedräkningen använder den senare av `presale_start` och `available_from` för nästa kommande produktsläpp. `countdown_lead_hours` avgör när klockan visas. Om produktvyn är tom används eventets `tickets_release_at`. Tider visas i svensk tidszon och nedräkningen utgår från besökarens klocka.

Driftsatt widget och betalning behöver verifieras i den valda Pretix-miljön, inklusive eventuella innehålls- och popupregler. Biljettsidan hanterar inga betalningar eller Pretix-nycklar.

## Lokal verifiering

Kör `npm run typecheck`, `npm run lint`, `npm test` och `npm run build`. Vitest använder mockad Supabase och kräver ingen nätverksåtkomst. Routningen hämtar sidornas JavaScript vid navigering.
