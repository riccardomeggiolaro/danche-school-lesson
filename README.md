# Lezioni video

App mobile (iOS e Android) per rivedere le lezioni video dei corsi di più scuole.

- Gli **insegnanti** aggiungono a un corso della loro scuola una lezione con titolo, data e il
  video: **caricano il file** (mp4, mov, m4v, webm) sul server oppure incollano un **link**
  (YouTube, Vimeo, Google Drive, file diretto o qualsiasi pagina).
- Gli **studenti** si iscrivono al corso con un codice e guardano le lezioni dentro l'app,
  senza vedere il link.

```
 app Flutter ──HTTPS──▶ Caddy ──▶ API FastAPI ──▶ PostgreSQL (utenti, scuole, corsi, lezioni)
      │                              └──▶ volume media (video caricati, streaming con link a scadenza)
      └──── link esterni ────▶ YouTube / Vimeo / Drive / altri siti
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
- Menu in basso: **Corsi** e **Profilo** per tutti, **Scuola** per gli admin (**Scuole** per il
  gestore). "Ho un invito da insegnante" nel Profilo compare solo a insegnanti e admin, per
  entrare in un'altra scuola; uno studente che diventa insegnante lo promuove l'admin dalla
  sezione Scuola. Gli studenti non possono lasciare un corso da soli: li rimuove l'insegnante.
- Admin e insegnanti di una scuola gestiscono le lezioni di tutti i corsi di quella scuola.

## I video

Nel form della lezione l'insegnante sceglie tra:

- **Carica file**: il video (`.mp4`, `.mov`, `.m4v`, `.webm`) va sul server, nel volume `media`.
  Lo streaming parte dal server con un link valido qualche ora e solo per chi può vedere il
  corso; il player dell'app non offre download. Limite di dimensione: `MAX_UPLOAD_MB`
  (default 4096). Eliminando la lezione, il corso o la scuola il file viene cancellato.
  Spazio disco e banda sono a carico del server: un'ora di video in 1080p pesa 1–3 GB.
- **Link** (`https`), riconosciuto in automatico:

| Link | Riproduzione nell'app |
|---|---|
| file diretto `.mp4` / `.webm` / `.mov`, playlist `.m3u8` | player nativo |
| YouTube (anche "non in elenco") | player YouTube |
| Vimeo (anche link privati con hash) | player Vimeo |
| Google Drive (condiviso "chiunque abbia il link") | anteprima di Drive |
| qualsiasi altra pagina (OneDrive, Dropbox, …) | pagina aperta dentro l'app |

Con i link il blocco del download dipende dal servizio: Drive, per esempio, mostra il proprio
pulsante di download se l'insegnante non lo disattiva nelle impostazioni di condivisione. Per le
pagine generiche e per Drive l'app offre anche "Apri fuori dall'app", nel caso il sito non si
lasci incorporare.

## Prova in rete locale (PC Linux + telefono Android)

Serve un PC con Docker; il telefono deve essere sulla stessa Wi-Fi. Metti l'APK di prova in
`download/lezioni.apk` (facoltativo, per scaricarlo dal telefono), poi:

```bash
./prova.sh
```

La prima volta scarica le immagini e compila la versione web (qualche minuto). Alla fine stampa:

- l'indirizzo per il **PC** (`http://localhost:8000`, è l'app in versione web);
- l'indirizzo da scrivere nell'app sul **telefono** (tocca **Server** nella schermata di accesso),
  es. `192.168.1.20:8000`;
- il link per scaricare l'APK dal telefono e le credenziali del **gestore**
  (`gestore@prova.it` / `password123`, cambiabili con `SUPERADMIN_EMAIL` e `SUPERADMIN_PASSWORD`
  prima del primo avvio).

Altri comandi: `./prova.sh ferma`, `./prova.sh reset` (cancella i dati di prova),
`./prova.sh log`, `./prova.sh stato`. Porta diversa: `PORTA=9000 ./prova.sh`.

Se il telefono non si collega, lo script segnala se il firewall blocca la porta
(es. `sudo ufw allow 8000/tcp`).

L'APK di prova si compila con:

```bash
flutter build apk --release --android-project-arg=cleartext=true
```

`cleartext=true` permette all'app di parlare in `http` con il PC: per l'APK definitivo, che parla
in `https` con il server vero, si omette.

## Avvio del server

Requisiti: una VPS con Docker, un nome DNS che punta alla VPS, porte 80 e 443 aperte.

```bash
cp .env.example .env
```

Modifica `.env` (dominio, password del database, `JWT_SECRET`, credenziali del gestore), poi:

```bash
docker compose up -d --build
```

Caddy ottiene da solo il certificato HTTPS. Su `https://<DOMAIN>` c'è la versione web dell'app
(comoda per gli insegnanti dal PC), le API sono su `https://<DOMAIN>/api` e la documentazione
interattiva su `https://<DOMAIN>/docs`.

### Primo utilizzo

1. Nell'app accedi con `SUPERADMIN_EMAIL` / `SUPERADMIN_PASSWORD`.
2. Sezione **Scuole** (menu in basso) → **Nuova scuola**, apri la scuola → **Invita insegnante**
   → ruolo **Admin**: dai il codice al responsabile della scuola.
3. L'admin si registra con "Ho un invito da insegnante" e dalla sezione **Scuola** invita gli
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

L'indirizzo del server si imposta dalla schermata di accesso (**Server**), oppure si fissa in
compilazione con `API_URL`. Su emulatore Android con il backend sul PC l'indirizzo è
`10.0.2.2:8000`.

```bash
flutter run
```

Con il server già impostato:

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

- I video caricati non vengono ricompressi: conviene caricarli già in mp4 (H.264) a una
  risoluzione ragionevole.
- Nessun recupero password via email (l'admin può rimuovere e reinvitare).
- Nessun limite ai tentativi di login.
- Nessuna notifica push per le nuove lezioni.
