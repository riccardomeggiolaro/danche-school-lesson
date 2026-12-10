# Lezioni video

App mobile (iOS e Android) per rivedere le lezioni video dei corsi di più scuole.

- Gli **insegnanti** aggiungono a un corso della loro scuola una lezione con titolo, data e il
  **link al video**, che resta sul loro cloud: il server non ospita né trasmette i video.
- Gli **studenti** si iscrivono al corso con un codice e guardano le lezioni in streaming dentro
  l'app: nessun pulsante di download e il link non viene mai mostrato.

```
 app Flutter ──HTTPS──▶ Caddy ──▶ API FastAPI ──▶ PostgreSQL
      │                         (utenti, scuole, corsi, link)
      └──── streaming diretto ────▶ cloud dell'insegnante (.mp4 / .m3u8)
```

## Ruoli e accessi

| Chi | Come entra | Cosa fa |
|---|---|---|
| Gestore piattaforma | account da `.env` (`SUPERADMIN_*`) | crea le scuole e l'invito per il loro admin |
| Admin di scuola | codice invito (ruolo admin) | invita insegnanti/admin, gestisce membri e corsi |
| Insegnante | codice invito (ruolo insegnante) | crea corsi, aggiunge/modifica lezioni, vede e rimuove gli iscritti |
| Studente | codice del corso | vede solo i corsi a cui è iscritto |

- Il codice invito è **monouso** e scade dopo `INVITE_VALID_DAYS` giorni (default 14).
- Il codice del corso si può **rigenerare**: il vecchio smette di funzionare, gli iscritti restano.
- Una persona può essere insegnante in una scuola e studente in un'altra.
- Admin e insegnanti di una scuola gestiscono le lezioni di tutti i corsi di quella scuola.

## I video

L'insegnante incolla un link **https diretto** a:

- un file `.mp4` / `.m4v`, oppure
- una playlist HLS `.m3u8` (consigliata per video lunghi: qualità adattiva).

Va bene qualunque spazio che dia un link diretto al file, ad esempio un bucket S3 / Cloudflare R2 /
Backblaze B2, Bunny Storage, un NAS esposto in https, Dropbox (link condiviso con `?raw=1` al posto
di `?dl=0`). **Google Drive e OneDrive di solito non danno un link diretto al file**, quindi l'app
non li accetta: il link di condivisione apre una pagina web, non il video.

Il blocco del download è "di comodità": l'app non mostra il link né offre il download, e il server
dà il link solo a chi è iscritto al corso, ma chi intercetta il traffico del telefono può comunque
ricavarlo. Per una protezione vera servono link firmati a scadenza (es. Bunny Stream, Cloudflare
Stream), che si possono aggiungere in seguito.

## Avvio del server

Requisiti: una VPS con Docker, un nome DNS che punta alla VPS, porte 80 e 443 aperte.

```bash
cp .env.example .env
```

Modifica `.env` (dominio, password del database, `JWT_SECRET`, credenziali del gestore), poi:

```bash
docker compose up -d --build
```

Caddy ottiene da solo il certificato HTTPS. Le API sono su `https://<DOMAIN>/api`, la
documentazione interattiva su `https://<DOMAIN>/docs`.

### Primo utilizzo

1. Nell'app accedi con `SUPERADMIN_EMAIL` / `SUPERADMIN_PASSWORD`.
2. Menu → **Gestione scuole** → **Nuova scuola**, apri la scuola → **Invita insegnante** → ruolo
   **Admin**: dai il codice al responsabile della scuola.
3. L'admin si registra con "Ho un invito da insegnante" e da **Gestisci &lt;scuola&gt;** invita gli
   insegnanti.
4. L'insegnante crea un corso (**Nuovo corso**), apre la scheda **Studenti** e condivide il codice
   di iscrizione; poi aggiunge le lezioni con **Nuova lezione**.
5. Gli studenti si registrano inserendo il codice del corso (o dopo, con **Iscriviti**).

## App mobile

```bash
cd mobile
```

```bash
flutter pub get
```

Su emulatore Android con il backend in locale (`http://10.0.2.2:8000` è il default):

```bash
flutter run
```

Contro il server vero:

```bash
flutter run --dart-define=API_URL=https://lezioni.tuodominio.it
```

Build per gli store:

```bash
flutter build appbundle --dart-define=API_URL=https://lezioni.tuodominio.it
```

```bash
flutter build ipa --dart-define=API_URL=https://lezioni.tuodominio.it
```

Prima della pubblicazione cambia l'identificativo `it.lezionivideo.lezioni_video`
(`android/app/build.gradle`, progetto Xcode) e le icone.

## Sviluppo backend

```bash
cd backend
```

```bash
python3 -m venv .venv && .venv/bin/pip install -r requirements-dev.txt
```

```bash
SUPERADMIN_EMAIL=admin@example.com SUPERADMIN_PASSWORD=password123 .venv/bin/uvicorn app.main:app --reload
```

```bash
.venv/bin/python -m pytest
```

Senza `DATABASE_URL` usa SQLite (`dev.db`). Le tabelle vengono create all'avvio; quando lo schema
cambierà conviene introdurre Alembic per le migrazioni.

## Limiti di questa prima versione

- Nessun recupero password via email (l'admin può rimuovere e reinvitare).
- Nessun limite ai tentativi di login.
- Nessuna notifica push per le nuove lezioni.
