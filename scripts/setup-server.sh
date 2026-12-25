#!/bin/sh
# Asks for the settings of your own server and writes .env (and .env.vercel when the data moves over from Vercel).
# Guide: docs/SERVER.md. Needs no root and changes nothing else; an existing .env is never overwritten.
set -eu
umask 077
cd "$(dirname "$0")/.."

fail() { echo "✗ $*" >&2; exit 1; }
[ ! -e .env ] || fail ".env gibt es schon. Zum Neuanfang erst umbenennen: mv .env .env.alt"
[ -t 0 ] || fail "Bitte direkt im Terminal starten."
trap 'stty echo 2>/dev/null || true; rm -f .env.neu .env.vercel.neu' EXIT
trap 'exit 130' INT TERM

# ask NAME "question" [default] – repeats until there is an answer; the answer lands in $NAME.
ask() {
  while :; do
    printf '%s%s: ' "$2" "${3:+ [$3]}"
    read -r answer || exit 1
    answer=$(printf %s "${answer:-${3:-}}" | tr -d "\r\"' ")
    [ -n "$answer" ] && break
    echo "  Das wird gebraucht."
  done
  eval "$1=\$answer"
}
# The same for secrets: not shown while typing. "leer" as third argument allows no answer.
secret() {
  while :; do
    printf '%s (Eingabe bleibt unsichtbar): ' "$2"
    stty -echo; read -r answer || exit 1; stty echo; echo
    answer=$(printf %s "$answer" | tr -d "\r\"' ")
    if [ -n "$answer" ] || [ "${3:-}" = leer ]; then break; fi
    echo "  Das wird gebraucht."
  done
  eval "$1=\$answer"
}
in_use() { ss -ltnH 2>/dev/null | awk '{print $4}' | grep -q ":$1\$"; }
free_port() { for port in "$@"; do in_use "$port" || { echo "$port"; return; }; done; fail "Keiner dieser Ports ist frei: $*"; }
b64url() { base64 | tr -d '\n=' | tr '/+' '_-'; }

app_port=$(free_port 3100 3101 3102 3103 3104)
tailnet=$(tailscale status --self --peers=false --json 2>/dev/null | sed -n 's/^[[:space:]]*"DNSName": "\(.*\)\.",*$/\1/p' | head -n 1) || true
https_port=
[ -z "$tailnet" ] || https_port=$(free_port 8443 10000)

echo "Zweisamen einrichten. Enter übernimmt den Vorschlag in [ ]."
echo
ask domain "Adresse der App (ohne https://)" "${tailnet:+$tailnet:$https_port}"
domain=${domain#https://}; domain=${domain%/}
ask emails "Eure zwei Google-Adressen, mit Komma getrennt"
case $emails in *@*,*@*) ;; *) fail "Das sind keine zwei Adressen: $emails" ;; esac
ask google_id "GOOGLE_CLIENT_ID"
secret google_secret "GOOGLE_CLIENT_SECRET"
secret anthropic "ANTHROPIC_API_KEY, Enter = ohne KI" leer
ask move "Daten von Vercel mitnehmen? (j/n)" j

case $move in
  [jJyY]*)
    move=1
    echo "Jetzt die alten Werte von Vercel:"
    secret token_key "TOKEN_ENCRYPTION_KEY"
    [ "$(printf %s "$token_key" | base64 -d 2>/dev/null | wc -c)" -eq 32 ] || fail "Das ist kein vollständiger TOKEN_ENCRYPTION_KEY."
    ask vapid_public "VAPID_PUBLIC_KEY"
    secret vapid_private "VAPID_PRIVATE_KEY"
    secret neon "DATABASE_URL_UNPOOLED (Neon, beginnt mit postgresql://)"
    case $neon in postgres://* | postgresql://*) ;; *) fail "Die Datenbank-Adresse beginnt nicht mit postgresql://" ;; esac
    secret blob "BLOB_READ_WRITE_TOKEN, Enter = keine Fotos" leer
    printf "DATABASE_URL_UNPOOLED='%s'\nBLOB_READ_WRITE_TOKEN='%s'\n" "$neon" "$blob" > .env.vercel.neu
    ;;
  *)
    move=
    token_key=$(openssl rand -base64 32)
    # P-256 key as DER: the private number is bytes 8–39, the public point the last 65.
    key=$(openssl ecparam -name prime256v1 -genkey -noout -outform DER | base64 | tr -d '\n')
    vapid_private=$(printf %s "$key" | base64 -d | head -c 39 | tail -c 32 | b64url)
    vapid_public=$(printf %s "$key" | base64 -d | tail -c 65 | b64url)
    ;;
esac

# Tailscale (or another proxy) does HTTPS → no Caddy.
case $domain in *.ts.net | *.ts.net:* | *:*) profiles= ;; *) profiles=caddy ;; esac
{
  echo "DOMAIN='$domain'"
  echo "COMPOSE_PROFILES=$profiles"
  echo "APP_PORT=$app_port"
  echo "ALLOWED_EMAILS='$emails'"
  echo "GOOGLE_CLIENT_ID='$google_id'"
  echo "GOOGLE_CLIENT_SECRET='$google_secret'"
  echo "POSTGRES_PASSWORD=$(openssl rand -hex 24)"
  echo "TOKEN_ENCRYPTION_KEY='$token_key'"
  echo "CRON_SECRET=$(openssl rand -hex 24)"
  echo "VAPID_PUBLIC_KEY='$vapid_public'"
  echo "VAPID_PRIVATE_KEY='$vapid_private'"
  echo "VAPID_SUBJECT='mailto:${emails%%,*}'"
  [ -z "$anthropic" ] || echo "ANTHROPIC_API_KEY='$anthropic'"
} > .env.neu
[ -z "$move" ] || mv .env.vercel.neu .env.vercel
mv .env.neu .env

echo
echo "✓ Einstellungen gespeichert (.env). Jetzt:"
echo
echo "1. In der Google Cloud beim OAuth-Client zusätzlich eintragen:"
echo "     JavaScript-Quelle:   https://$domain"
echo "     Weiterleitungs-URI:  https://$domain/api/auth/google/callback"
echo "2. Starten:"
if [ -n "$move" ]; then echo "     sudo ./scripts/move-from-vercel.sh"; else echo "     sudo docker compose up -d --build"; fi
case $domain in
  *.ts.net:*) echo "3. Über Tailscale erreichbar machen:"; echo "     sudo tailscale serve --bg --https=${domain##*:} http://127.0.0.1:$app_port" ;;
esac
