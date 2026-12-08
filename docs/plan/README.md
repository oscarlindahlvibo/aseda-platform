# Åseda Truckmeet 2027 – Huvudplan

Status: 2026-12-08. Ägare: huvudarkitekt (Claude). Detta är den gemensamma källan
för alla kodagenter. Läs den innan du börjar. Ändra den bara via PR mot
`aseda-platform` och med arkitektens godkännande.

Evenemanget: **2–4 juli 2027**, Åseda. Dagens datum ger ca 30 veckor.

## Dokument

| Fil | Innehåll |
| --- | --- |
| [01-arkitektur.md](01-arkitektur.md) | Beslutad arkitektur, repoansvar, gränssnitt, regler |
| [02-produktkrav-floden.md](02-produktkrav-floden.md) | Hur systemet används: användare, verksamhetsflöden |
| [03-funktionsinventering.md](03-funktionsinventering.md) | Vad som finns i varje repo och i produktion idag |
| [04-backlog.md](04-backlog.md) | Prioriterad backlog, ansvar, beroenden, acceptanskriterier |
| [05-migrering-test-release.md](05-migrering-test-release.md) | Migreringsplan, testplan, releaseplan |
| [briefs/](briefs/) | Uppdrag per Codex-konto |

## Tre principer

1. **Vertikala flöden före bredd.** Ingen ny tabell, vy eller modul utan ett
   flöde som använder den från början till slut mot riktig backend.
2. **Registrera en gång, återanvänd.** Samma uppgift går från sponsoravtal till
   faktura, hemsida, biljetter och motprestationer utan att skrivas om.
3. **Ingen data eller funktion tappas.** Produktionsdata i den delade databasen
   migreras och verifieras innan något gammalt stängs.

## Definition of Done (gäller varje flöde och modul)

En modul är färdig först när **hela användarflödet** fungerar från början till
slut: mot riktig Supabase (Auth, PostgREST, Storage, Realtime, Edge Functions),
med korrekt behörighet (RLS), validering, felhantering, tomma/laddande/felande
tillstånd, och automatiska integrationstester som körs i CI. Mockdata får bara
finnas i uttryckliga demo- och testmiljöer (`VITE_DEMO=true`, aldrig i
produktionsbygge). "Tabellen finns" och "sidan renderar" räknas inte.

## Arbetsgång

- En branch per uppgift: `<repo-konto>/<flödes-id>-<kort-namn>`, till exempel
  `c2/vf3-sponsoravtal`. Små commits, PR mot repots `main`.
- Gemensamma kontrakt (databasschema, RPC, vyer, Edge Function-API, behörigheter)
  ändras **endast i aseda-platform** och först efter att arkitekten godkänt en
  kontraktsändring (se 01-arkitektur, "Kontraktsregler").
- Arkitekten granskar varje PR mot acceptanskriterierna i 04-backlog och kör
  integrationstesterna mot den riktiga stacken innan merge.
