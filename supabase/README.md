# Lokal Supabase för Åseda Truckmeet

Installera Supabase CLI och starta Docker. Kör från repots rot.

```sh
supabase start
supabase db reset --local
supabase test db
supabase db lint --local --fail-on error
```

`db reset --local` återskapar den lokala databasen och raderar dess innehåll.
Baslinjen förutsätter en tom Supabase-databas. Välj ett eget lokalt projekt och
lediga portar i `config.toml` om en annan Supabase-stack redan använder dem.

Migrationen lägger in roller och behörigheter. Testerna skapar egna användare,
JWT-claims och testdata i en transaktion som rullas tillbaka. Lokal signup är
avstängd. För manuell testning kan operatören skapa en användare via lokal
Studio eller Auth Admin API och sedan köra
`select private.bootstrap_first_admin('<användarens uuid>');` som lokal
databasägare. Superadminrollen träder i kraft först vid `aal2` efter TOTP.

Data-API:t har `pub` som standardschema. Där kan `anon` läsa de publika
vyerna. Domänschemana kräver autentisering och använder RLS. `private` står
utanför Data-API:t. Vyerna i `pub` körs med ägarens läsrätt för att visa
utvalda kolumner och publicerade rader även när bastabellens RLS nekar
anroparen. Eventuella lintfynd om vyernas ägarrätt är därför avsiktliga.

[De äldre migrationerna](legacy-migrations/) är arkiverade. Den befintliga
webbklienten använder fortfarande det gamla schemat `truckmeet` och behöver
byta datakälla i en senare etapp.
