#!/bin/sh
# Aktiverar nginx-vhost + TLS för api.asedatruckmeet.se. Kräver sudo-lösenord (interaktivt).
# Kör:  ssh -t vibo-server 'sh ~/aseda-enable-nginx.sh'
# Rör bara api.asedatruckmeet.se. Befintliga vhostar lämnas orörda.
set -eu
HOST=api.asedatruckmeet.se
SRC="$(cd "$(dirname "$0")" && pwd)/nginx-api.asedatruckmeet.se.conf"
AV=/etc/nginx/sites-available/$HOST.conf
EN=/etc/nginx/sites-enabled/$HOST.conf
[ -e "$AV" ] && { echo "$AV finns redan, avbryter"; exit 1; }
sudo cp "$SRC" "$AV"
sudo ln -s "$AV" "$EN"
sudo nginx -t
sudo systemctl reload nginx
echo "Vhost aktiv på port 80. Hämtar certifikat..."
sudo certbot --nginx -d "$HOST" --redirect --non-interactive --agree-tos -m "${CERTBOT_EMAIL:?ange CERTBOT_EMAIL}"
sudo nginx -t && sudo systemctl reload nginx
curl -s -o /dev/null -w "https auth health: %{http_code}\n" "https://$HOST/auth/v1/health" -H "apikey: x"
