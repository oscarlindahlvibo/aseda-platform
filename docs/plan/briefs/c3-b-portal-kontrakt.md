UPPDRAG Codex 3 (asedatruckmeet) – B: deltagarportal, första vertikala flöde (VF4 frontend)
Worktree: aseda-web3 (samma branch, efter A).
Mål: truckägare/utställare kan anmäla sig, följa status och se sin profil/QR. Backend (truck-schemat) ägs av Codex 1.

1. Läs truck-schemat i aseda-platform (/Users/oscaranderson/Claude Code/aseda-wt-int/supabase/migrations, truck.* och pub.*) och dokumentera vad flödet behöver. Skriv docs/contract-requests/<datum>-truck-portal.md med exakt RPC/vyer som behövs: anonym anmälan (validering, e-postverifiering, spam/hastighetsgräns, bilduppladdning till Storage med signerade URL:er), statuskontroll via engångstoken, redigering av profil före publicering, publik truckprofil via pub, QR-data. Ge förslag på signaturer och felkoder. Bygg klart allt som kan byggas utan att vänta (UI, validering, tillstånd, typer).
2. Bygg UI i sajten: sida /anmal-truck (flerstegsformulär, tillgänglig, mobilvänlig), /min-anmalan (status via token), förbättra TruckProfilePage och TrucksPage (pub), felhantering och tomtillstånd. Klientvalidering med samma regler som kontraktet föreslår (zod eller motsvarande).
3. Använd ett tunt API-lager src/lib/portal.ts med interface och en riktig implementation mot supabase-js RPC; när RPC saknas visas ett tydligt "Anmälan öppnar snart"-tillstånd (ingen fejkad framgång). Demo/mock endast bakom VITE_DEMO.
4. Mina sidor: inloggning (befintlig auth), visa mina anmälningar och biljettorder om vyer finns i kontraktet, annars kontraktsbegäran.
5. Tester: enhets-/komponenttester för formulär och API-lager (mockad klient i test är OK), tillgänglighetskontroll, samt ett manuellt E2E-skript (hoppas över utan env).
Klart när: UI och API-lager är klara och bygger grönt, kontraktsbegäran är komplett och konkret nog för Codex 1 att implementera utan följdfrågor. Rapportera tydligt att flödet inte är verifierat end-to-end förrän backend levererat RPC:erna.
