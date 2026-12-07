# Arkiverade migrationer

De sju SQL-filerna hör till det tidigare schemat `truckmeet` och bevaras för
historik och framtida dataimport. De ersätts av en omstart från noll med
[`202612080000_core_foundation.sql`](../migrations/202612080000_core_foundation.sql).
Supabase CLI kör migrationerna i `supabase/migrations/`. Kör den nya baslinjen
mot en tom Supabase-databas och planera eventuell dataimport separat.
