# Auf dem eigenen Server

Statt Vercel + Neon + cron-job.org läuft hier alles auf einem Linux-Server mit Docker: Datenbank, App,
der 5-Minuten-Cron, Fotos (als Dateien) und auf Wunsch Caddy, der das HTTPS-Zertifikat selbst besorgt.

**Was du brauchst**

- Einen Linux-Server mit Docker und Docker Compose (`docker compose version`). Der Build braucht etwas Speicher –
  bei weniger als 2 GB RAM vorher Swap anlegen.
- Eine **Domain oder Subdomain**, deren DNS-Eintrag (A/AAAA) auf den Server zeigt. Eine nackte IP reicht nicht:
  Google-Login und Push gehen nur mit HTTPS und richtiger Domain.
- Offene Ports 80 und 443.

## 1. Google einrichten

`docs/SETUP.md`, Schritt 3 – nur mit deiner Domain statt der Vercel-Adresse:

- JavaScript-Quelle: `https://DEINE-DOMAIN`
- Weiterleitungs-URI: `https://DEINE-DOMAIN/api/auth/google/callback`

## 2. Code holen

```bash
git clone https://github.com/jonasbecker/zweisamen.git && cd zweisamen
```

## 3. Einstellungen

```bash
cp .env.server.example .env && chmod 600 .env
```

Secrets erzeugen und die vier Zeilen in `.env` übernehmen (die leeren ersetzen):

```bash
docker run --rm -v "$PWD/scripts:/s:ro" node:22-slim node /s/generate-secrets.mjs
```

Datenbank-Passwort für `POSTGRES_PASSWORD`:

```bash
openssl rand -hex 24
```

Dann in `.env` noch `DOMAIN`, `ALLOWED_EMAILS`, `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET` und `VAPID_SUBJECT`
eintragen. `POSTGRES_PASSWORD` und `TOKEN_ENCRYPTION_KEY` danach **nicht mehr ändern**.

**Läuft auf dem Server schon ein Reverse Proxy** (nginx, Traefik, Caddy …)? Dann `COMPOSE_PROFILES=` leer lassen und
ihn auf `127.0.0.1:3000` zeigen lassen (anderer Port: `APP_PORT`). Bei nginx gehören diese Zeilen dazu, sonst
scheitern Knöpfe und Foto-Uploads:

```nginx
location / {
    proxy_pass http://127.0.0.1:3000;
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_buffering off;
    client_max_body_size 5m;
}
```

## 4. Starten

```bash
docker compose up -d --build
```

Die Tabellen legt die App beim Start selbst an. Nach ein, zwei Minuten: `https://DEINE-DOMAIN` öffnen, anmelden,
**Einstellungen → Läuft alles?** ansehen. Weiter mit „Meilenstein 1 testen“ in `docs/SETUP.md`, Schritt 5
(cron-job.org und Vercel Blob entfallen).

## Betrieb

Update einspielen:

```bash
git pull && docker compose up -d --build
```

Logs (`[cron]`, `[tick]`, `[push]`, `[dates]`):

```bash
docker compose logs -f app cron
```

Backup – Datenbank und Fotos (am besten täglich per Cron und auf ein anderes Gerät kopieren; die `.env` gehört dazu):

```bash
docker compose exec -T db pg_dump -U zweisamen --clean --if-exists zweisamen | gzip > zweisamen-db.sql.gz
```

```bash
docker compose exec -T app tar -C /data/photos -czf - . > zweisamen-fotos.tar.gz
```

Zurückspielen:

```bash
gunzip -c zweisamen-db.sql.gz | docker compose exec -T db psql -U zweisamen -q zweisamen
```

```bash
docker compose exec -T app tar -C /data/photos -xzf - < zweisamen-fotos.tar.gz
```

`docker compose down` stoppt alles und behält die Daten. **`docker compose down -v` löscht Datenbank und Fotos.**

## Umzug von Vercel

Die alten Werte von `TOKEN_ENCRYPTION_KEY` und `VAPID_*` übernehmen, sonst müsst ihr Kalender und Push neu verbinden.
Datenbank (Neon) und Fotos (Vercel Blob) ziehen nicht von selbst um. Push ist an die Domain gebunden: nach einem
Wechsel der Adresse beide die App neu installieren und Push neu aktivieren.
