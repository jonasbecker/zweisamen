# Auf dem eigenen Server

Statt Vercel + Neon + cron-job.org läuft hier alles auf einem Linux-Server mit Docker: Datenbank, App,
der 5-Minuten-Cron, Fotos (als Dateien) und auf Wunsch Caddy, der das HTTPS-Zertifikat selbst besorgt.

**Was du brauchst**

- Einen Linux-Server mit Docker und Docker Compose (`docker compose version`). Der Build braucht etwas Speicher –
  bei weniger als 2 GB RAM vorher Swap anlegen.
- **Mit Tailscale** (z. B. Homelab): sonst nichts – siehe „Mit Tailscale“. Die nächsten zwei Punkte gelten nur ohne.
- Eine **Domain oder Subdomain**, deren DNS-Eintrag (A/AAAA) auf den Server zeigt. Eine nackte IP reicht nicht:
  Google-Login und Push gehen nur mit HTTPS und richtiger Domain.
- Offene Ports 80 und 443.

## 1. Google einrichten

`docs/SETUP.md`, Schritt 3 – nur mit deiner Domain statt der Vercel-Adresse:

- JavaScript-Quelle: `https://DEINE-DOMAIN`
- Weiterleitungs-URI: `https://DEINE-DOMAIN/api/auth/google/callback`

## 2. Code holen

Ab hier läuft alles **auf dem Server**, nicht auf deinem Rechner. Also zuerst anmelden (Name und Adresse stehen beim
Anbieter): `ssh NAME@DEIN-SERVER`. Danach steht links im Terminal der Name des Servers.

```bash
git clone https://github.com/jonasbecker/zweisamen.git && cd zweisamen
```

## 3. Einstellungen

Der Assistent fragt alles ab, erzeugt die Secrets und schreibt `.env`. Am Ende zeigt er die nächsten Befehle:

```bash
./scripts/setup-server.sh
```

Oder von Hand:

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

## Mit Tailscale

Läuft Tailscale auf dem Server, braucht es keine Domain und keine offenen Ports: Die App bekommt die Adresse
`https://SERVER.TAILNET.ts.net:8443` mit echtem Zertifikat. Port 443 bleibt für anderes frei. Der Assistent schlägt
die Adresse vor; von Hand sind es `DOMAIN=SERVER.TAILNET.ts.net:8443`, `COMPOSE_PROFILES=` und ein freier `APP_PORT`.
Nach dem Starten einmal:

```bash
sudo tailscale serve --bg --https=8443 http://127.0.0.1:APP_PORT
```

Das gilt auch nach einem Neustart weiter. Erreichbar ist die App dann nur für Geräte in deinem Tailnet: Auf beiden
Handys muss Tailscale laufen, die zweite Person lädst du in der Tailscale-Verwaltung ein. Soll es ohne Tailscale auf
den Handys gehen, macht `tailscale funnel` statt `tailscale serve` die App öffentlich erreichbar (Login weiter nur für
`ALLOWED_EMAILS`).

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

Nimmt Datenbank (Neon) und Fotos (Vercel Blob) mit. Die alten Daten werden nur gelesen und bleiben, wie sie sind.
Schritte 1 bis 3 von oben zuerst, Schritt 4 (Starten) übernimmt der Umzug.
Mit dem Assistenten (`./scripts/setup-server.sh`) sind die Punkte 1 und 2 schon erledigt.

1. In `.env` bei `TOKEN_ENCRYPTION_KEY` und `VAPID_*` die **alten Werte von Vercel** eintragen, nicht die neu erzeugten.
   Sonst müsst ihr Kalender und Push neu einrichten.
2. Auf dem Server im Ordner `zweisamen` die Datei `.env.vercel` anlegen (`nano .env.vercel`), mit zwei Zeilen:

   ```
   DATABASE_URL_UNPOOLED=postgresql://…
   BLOB_READ_WRITE_TOKEN=vercel_blob_rw_…
   ```

   Die erste steht in Neon unter **Connect** (Connection pooling = aus), die zweite bei Vercel im Blob-Speicher bzw.
   unter **Environment Variables**. Ohne Fotos entfällt die zweite.
3. cron-job.org pausieren und die App bis zum Ende nicht benutzen – was danach noch bei Vercel passiert, fehlt sonst.
4. Umziehen:

   ```bash
   ./scripts/move-from-vercel.sh
   ```

   Am Ende steht „✓ Umgezogen“. Bricht er ab, steht die Ursache darüber. Gibt es auf dem Server schon Nutzer, macht
   er nur mit `--force` weiter: damit werden die Daten auf dem Server durch die alten **ersetzt**.
5. App auf dem Server öffnen und prüfen: Dates, Ideen, Fotos, **Einstellungen → Läuft alles?**
6. Dann die App bei Vercel pausieren und `.env.vercel` löschen (`rm .env.vercel`). Laufen beide weiter, verschicken
   beide Erinnerungen und eure Daten laufen auseinander. Neon und Blob erst löschen, wenn auf dem Server ein paar Tage
   alles läuft und es ein Backup gibt.

Mit neuer Adresse: beide melden sich neu an, löschen die alte App vom Home-Bildschirm, installieren die neue und
schalten Push dort wieder ein.
