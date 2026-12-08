#!/bin/sh
# Röktest mot den körande stacken. Läser ANON_KEY ur ~/aseda-supabase/.env (skrivs aldrig ut).
# Kontrollerar att anon bara når pub, att registrering är stängd och att känsliga scheman är dolda.
BASE=${1:-http://127.0.0.1:58000}   # t.ex. https://api.asedatruckmeet.se; CURL_ARGS="--resolve host:443:127.0.0.1" om serverns DNS saknar namnet
KEY=$(grep -E '^ANON_KEY=' "$HOME/aseda-supabase/.env" | cut -d= -f2-)
fail=0
check() { # beskrivning, förväntad kod, faktisk kod
  if [ "$2" = "$3" ]; then printf 'OK    %s (%s)\n' "$1" "$3"; else printf 'FEL   %s: väntade %s, fick %s\n' "$1" "$2" "$3"; fail=1; fi
}
code() { curl -s $CURL_ARGS -o /dev/null -w '%{http_code}' "$@"; }
H="apikey: $KEY"; A="Authorization: Bearer $KEY"

check "Auth hälsa"                         200 "$(code "$BASE/auth/v1/health" -H "$H")"
check "pub.events läsbar för anon"         200 "$(code "$BASE/rest/v1/events?select=id&limit=1" -H "$H" -H "$A" -H "Accept-Profile: pub")"
check "pub.sponsors läsbar för anon"       200 "$(code "$BASE/rest/v1/sponsors?select=slug&limit=1" -H "$H" -H "$A" -H "Accept-Profile: pub")"
for s in core staff sponsor ticketing truck bar event cms; do
  c=$(code "$BASE/rest/v1/events?select=id&limit=1" -H "$H" -H "$A" -H "Accept-Profile: $s")
  case "$c" in 401|403|404|406) printf 'OK    anon nekas i schema %s (%s)\n' "$s" "$c";; *) printf 'FEL   anon fick %s i schema %s\n' "$c" "$s"; fail=1;; esac
done
for s in audit private; do
  c=$(code "$BASE/rest/v1/x?select=1" -H "$H" -H "$A" -H "Accept-Profile: $s")
  case "$c" in 400|401|403|404|406) printf 'OK    schema %s inte exponerat (%s)\n' "$s" "$c";; *) printf 'FEL   schema %s svarade %s\n' "$s" "$c"; fail=1;; esac
done
check "Öppen registrering är stängd" 422 "$(code -X POST "$BASE/auth/v1/signup" -H "$H" -H 'Content-Type: application/json' -d '{"email":"smoke@example.invalid","password":"Smoke-test-12345!"}')"
exit $fail
