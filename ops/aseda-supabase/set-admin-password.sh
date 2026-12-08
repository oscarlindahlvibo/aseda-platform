#!/bin/sh
# Sätter lösenord för ett befintligt adminkonto. Lösenordet skrivs dolt och lagras bara i Supabase Auth.
# Kör:  ssh -t vibo-server 'sh ~/aseda-set-password.sh oscar@asedatruckmeet.se'
set -eu
EMAIL=${1:?ange e-postadress}
E="$HOME/aseda-supabase/.env"
SK=$(grep -E '^SERVICE_ROLE_KEY=' "$E" | cut -d= -f2-)
API=http://127.0.0.1:58000
id=$(curl -s "$API/auth/v1/admin/users?per_page=200" -H "apikey: $SK" -H "Authorization: Bearer $SK" \
  | python3 -c 'import sys,json; e=sys.argv[1].lower(); print(next((u["id"] for u in json.load(sys.stdin).get("users",[]) if u.get("email","").lower()==e),""))' "$EMAIL")
[ -n "$id" ] || { echo "Hittar ingen användare med $EMAIL"; exit 1; }
printf 'Nytt lösenord (minst 14 tecken, syns inte): '; stty -echo; read -r p1; stty echo; echo
printf 'Upprepa: '; stty -echo; read -r p2; stty echo; echo
[ "$p1" = "$p2" ] || { echo "Lösenorden matchar inte"; exit 1; }
[ ${#p1} -ge 14 ] || { echo "För kort"; exit 1; }
body=$(python3 -c 'import json,sys; print(json.dumps({"password":sys.argv[1]}))' "$p1")
code=$(curl -s -o /dev/null -w '%{http_code}' -X PUT "$API/auth/v1/admin/users/$id" -H "apikey: $SK" -H "Authorization: Bearer $SK" -H 'Content-Type: application/json' -d "$body")
[ "$code" = "200" ] && echo "Lösenord satt för $EMAIL. Logga in på personal.asedatruckmeet.se/#/admin och aktivera TOTP." || echo "Misslyckades (HTTP $code)"
