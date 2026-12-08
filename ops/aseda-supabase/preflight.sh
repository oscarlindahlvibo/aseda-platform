#!/bin/sh
# Förkontroll inför installation. ENBART LÄSNING: ändrar inget.
# Kör på servern:  sh preflight.sh
fail=0
ok()   { printf 'OK    %s\n' "$1"; }
bad()  { printf 'FEL   %s\n' "$1"; fail=1; }
warn() { printf 'VARN  %s\n' "$1"; }

for port in 58000 55432 56543; do
  if ss -ltnH | awk '{print $4}' | grep -qE "[:.]${port}$"; then bad "Port ${port} är upptagen"; else ok "Port ${port} är ledig"; fi
done
docker info >/dev/null 2>&1 && ok "Docker svarar" || bad "Docker svarar inte"
docker compose version >/dev/null 2>&1 && ok "docker compose finns" || bad "docker compose saknas"
avail_gb=$(df -P / | awk 'NR==2{print int($4/1048576)}')
[ "$avail_gb" -ge 30 ] && ok "Ledigt diskutrymme: ${avail_gb} GB" || bad "För lite disk: ${avail_gb} GB (kräver 30)"
mem_gb=$(free -g | awk '/Mem:/{print $7}')
[ "$mem_gb" -ge 6 ] && ok "Tillgängligt minne: ${mem_gb} GB" || warn "Lite minne: ${mem_gb} GB (stacken vill ha ~6 GB)"
for n in supabase-aseda-db supabase-aseda-envoy; do
  docker ps -a --format '{{.Names}}' | grep -qx "$n" && bad "Container $n finns redan" || ok "Container $n finns inte (bra)"
done
[ -e "$HOME/aseda-supabase" ] && bad "$HOME/aseda-supabase finns redan" || ok "$HOME/aseda-supabase är ledig"
host=${1:-api.asedatruckmeet.se}
ip=$(getent hosts "$host" | awk '{print $1}' | head -1)
[ -n "$ip" ] && ok "DNS $host → $ip (kontrollera att det är serverns publika IP)" || warn "DNS för $host saknas ännu (behövs före certbot)"
[ -f /etc/nginx/sites-enabled/api.asedatruckmeet.se.conf ] && warn "nginx-konfig finns redan"
exit $fail
