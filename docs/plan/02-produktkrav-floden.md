# 02 – Produktkrav och användarflöden

## Användare

| Roll | Produkt | Typisk användning |
| --- | --- | --- |
| Projektledare/admin (super_admin) | Manager (desktop) | Överblick, beslut, godkännanden, alla moduler |
| Områdesansvariga (tillstånd, ekonomi, sponsor, funktionärer, trucks, scen, område) | Manager | Egen modul + uppgifter |
| Sponsoransvarig | Manager | CRM, avtal, leveranser |
| Funktionär/personal | Appen (mobil) | Schema, passbyten, personalliggare, chatt, notiser |
| Barpersonal, kök, lager, ordningsvakt, serveringsansvarig | Appen (mobil/surfplatta) | Driftläge |
| Truckägare/utställare | Webb (portal) | Anmälan, profil, plats, QR, tävling |
| Besökare | Webb | Information, biljetter, program, karta |
| Sponsor | Webb (länk/portal) | Se sina motprestationer, ladda upp logotyp |

## Startsidan i Manager ("Ledningscentralen")

En skärm som svarar på: *hur går förberedelserna, vad måste göras nu, vad riskerar
bli sent?* Innehåll (alla siffror från riktiga data, inga hårdkodade):
- Nedräkning och eventets stadium.
- Framdrift per arbetsområde (klara/totala uppgifter, viktat).
- "Kräver åtgärd": försenade uppgifter, uppgifter utan ansvarig, utgående
  tillstånd/avtal, obetalda fakturor, obemannade pass, ogranskade truckanmälningar,
  innehåll i granskning.
- Riskindikatorer: områden vars kritiska sökväg (beroenden) når deadline.
- Biljettförsäljning mot mål, sponsorintäkt mot mål, budgetutfall mot prognos.
- Egna uppgifter och notiser för inloggad användare.

## Verksamhetsflöden (vertikala snitt)

Varje flöde är en leveransenhet. Stegen är acceptanskriterier; se 04-backlog.

### VF1 Inloggning, roller, ledningscentral
Admin loggar in (lösenord + TOTP), ser ledningscentralen, bjuder in en användare,
tilldelar roll per event, användaren loggar in och ser bara det rollen tillåter.

### VF2 Projektplanering
Skapa arbetsområde → uppgifter med ansvarig, deadline, checklista, beroenden,
dokument, risk → uppgift blir försenad → syns på ledningscentralen och som notis
till ansvarig → klarmarkering uppdaterar framdrift. Tillstånd och
myndighetskontakter är uppgiftstyper med datum, handläggare, status och bilagor.

### VF3 Sponsoravtal → allt annat
Lead (tips/CRM) → offert → avtal (paket) signerat → **automatiskt**: fakturaunderlag,
fribiljetter (Pretix-voucher), reklamplatser, motprestationsuppgifter med
ansvarig/deadline, sponsorprofil i utkast med logotyp → granskning → publicering
på hemsidan → uppföljning av levererade motprestationer → fakturastatus.

### VF4 Truck/utställare
Anmälan på webben (portal) → granskning i Manager → godkänd: truckprofil,
startnummer, QR-kod, platstilldelning på karta, publik presentation → incheckning
på plats (skanna QR) → tävlingsdeltagande, röstning, resultat.
Företagsutställare följer samma flöde med avtal/faktura.

### VF5 Funktionärer
Rekrytering (formulär/länk) → profil + tillgänglighet → schemaläggning mot
behovsplan → publicering till personal (notis) → passbyte → in/utcheckning →
personalliggare (Skatteverkskrav) → arkiv efter evenemang.

### VF6 Biljetter
Produkter i Pretix → synk → hemsida visar utbud/kapacitet → köp i Pretix →
webhook → order i systemet → incheckning i Manager/appen → statistik på
ledningscentralen.

### VF7 Artister och program
Artist, bokning, tekniska krav (rider), scen, körschema → program i utkast →
granskning → publicering uppdaterar hemsidan, interna scheman och
informationsskärmar samtidigt.

### VF8 Område och karta
Platskartan (POI, zoner, rutter, truckplatser) som underlag för platstilldelning,
logistik och publik karta, versionerad per event.

### VF9 Hemsidesadministration
Redigera sidor/nyheter/FAQ/besöksinfo i utkast → förhandsvisning mot riktig
sajt → granskning → publicering → versionshistorik och återställning.

### VF10 Ekonomi, leverantörer, inköp
Budget per kategori och rad → leverantör + avtal → inköp/faktura → utfall mot
prognos på ledningscentralen. Sponsorintäkter och biljettintäkter matas in
automatiskt.

### VF11 Årsöverföring
`rollover_event(2026→2027)` kopierar planeringsmallar, arbetsområden,
checklistor, budgetstruktur, schemamallar, karta, kommunikationsmallar. Historik
oförändrad. Sponsorer och truckar kopieras som "återkommande"-poster utan
avtal.

### VF12 Kommunikation och dokument
Notiser (push/e-post), interna meddelanden, dokumentbibliotek per område med
behörighet och versioner.

### VF13 Barorder i Manager
Bar, kök, lager, inköp, ärenden, ordningsvakter, chatt, informationsskärmar,
personalliggare – på nya databasen och behörighetsmodellen, med offline-stöd i
driftläge.

## Informationsflöden som ska ske automatiskt

| Källa | Händelse | Effekt |
| --- | --- | --- |
| Sponsoravtal signerat | `sponsor.deal.won` | Faktura, voucher, reklamplats, uppgifter, profilutkast |
| Truckanmälan godkänd | `truck.approved` | Profil, startnummer, QR, platsförslag, tävlingsrad |
| Program publicerat | `program.published` | Hemsida (`pub`), personalscheman, skärmar |
| Pretix-order | `ticket.order.paid` | Orderlista, statistik, ev. funktionärs-/sponsorkoppling |
| Pass publicerat | `staff.schedule.published` | Notis, personalvy |
| Uppgift försenad | `plan.task.overdue` | Notis, ledningscentral |
