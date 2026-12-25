#!/bin/sh
# Moves the data of the Vercel deployment (Neon database, Vercel Blob photos) to this server.
# Guide: docs/SERVER.md, "Umzug von Vercel". Only reads from Neon and Blob – the old data stays as it is.
# Refuses to replace a database that already has users; --force overrides that (and makes a second run possible).
set -eu
umask 077
cd "$(dirname "$0")/.."

fail() { echo "✗ $*" >&2; exit 1; }
# Not sourced: a database URL contains "&". Quotes and Windows line ends go.
value() { sed -n "s/^$1=//p" .env.vercel | tail -n 1 | tr -d '\r' | sed -e 's/^"\(.*\)"$/\1/' -e "s/^'\(.*\)'\$/\1/"; }
target() { docker compose exec -T db psql -U zweisamen -d zweisamen -v ON_ERROR_STOP=1 -qtA "$@"; }
# A client at least as new as Neon's server (pg_dump refuses newer servers).
source_db() { docker run --rm -i -e OLD_URL postgres:18-alpine sh -c "$1"; }

[ -f .env ] || fail ".env fehlt (docs/SERVER.md, Schritt 3)."
[ -f .env.vercel ] || fail ".env.vercel fehlt (docs/SERVER.md, „Umzug von Vercel“)."
OLD_URL=$(value DATABASE_URL_UNPOOLED)
[ -n "$OLD_URL" ] || OLD_URL=$(value DATABASE_URL)
[ -n "$OLD_URL" ] || fail "In .env.vercel fehlt DATABASE_URL_UNPOOLED."
BLOB_READ_WRITE_TOKEN=$(value BLOB_READ_WRITE_TOKEN)
export OLD_URL BLOB_READ_WRITE_TOKEN

echo "→ Alte Datenbank prüfen …"
photos=$(source_db "psql \"\$OLD_URL\" -v ON_ERROR_STOP=1 -qtAc \"select count(*) from date_photos where full_path not like 'demo/%'\"") || fail "Alte Datenbank nicht erreichbar."
[ "$photos" = 0 ] || [ -n "$BLOB_READ_WRITE_TOKEN" ] || fail "Es gibt $photos Fotos, aber in .env.vercel fehlt BLOB_READ_WRITE_TOKEN."

echo "→ App bauen, Datenbank starten …"
docker compose build app
docker compose up -d --wait db
if [ "$(target -c "select to_regclass('public.users') is not null")" = t ] && [ "$(target -c 'select count(*) from users')" != 0 ] && [ "${1:-}" != --force ]; then
  fail "Auf dem Server gibt es schon Nutzer. Mit --force werden seine Daten durch die alten ERSETZT."
fi
docker compose stop app cron

echo "→ Datenbank kopieren …"
dump=$(mktemp)
trap 'rm -f "$dump"' EXIT
source_db 'pg_dump "$OLD_URL" --no-owner --no-acl -n public -n drizzle' > "$dump" || fail "Kopieren aus der alten Datenbank fehlgeschlagen. Auf dem Server wurde nichts geändert."
# All or nothing. transaction_timeout is newer than this server's Postgres.
{
  echo "DROP SCHEMA IF EXISTS public CASCADE; DROP SCHEMA IF EXISTS drizzle CASCADE;"
  grep -v '^SET transaction_timeout' "$dump"
} | target --single-transaction > /dev/null || fail "Einspielen fehlgeschlagen. Die Datenbank auf dem Server ist unverändert."
target -F ' ' -c "select '  ' || (select count(*) from users) || ' Nutzer, ' || (select count(*) from ideas) || ' Ideen, ' || (select count(*) from date_plans) || ' Dates, ' || (select count(*) from date_photos) || ' Fotos'"

echo "→ Fotos kopieren und Schlüssel prüfen …"
docker compose run --rm --no-deps -T -e BLOB_READ_WRITE_TOKEN app node scripts/move-photos.mjs || fail "Noch nicht fertig (siehe oben). Danach noch einmal mit --force starten."

docker compose up -d --wait app
docker compose up -d
echo "✓ Umgezogen. Jetzt cron-job.org abschalten und die App bei Vercel pausieren (docs/SERVER.md)."
