# Lezioni video

App mobile (iOS e Android) per rivedere le lezioni video dei corsi di più scuole.

- Gli **insegnanti** aggiungono a un corso della loro scuola una lezione con titolo, data e il
  video: **caricano il file** (mp4, mov, m4v, webm) sul server oppure incollano un **link**
  (YouTube, Vimeo, Google Drive, file diretto o qualsiasi pagina).
- Gli **studenti** entrano nella scuola con il suo codice (o un invito), l'insegnante assegna
  loro i corsi e guardano le lezioni dentro l'app, senza vedere il link.

```
 app Flutter ──HTTPS──▶ Caddy ──▶ API FastAPI ──▶ PostgreSQL (utenti, scuole, corsi, lezioni)
      │                              └──▶ volume media (video caricati, streaming con link a scadenza)
      └──── link esterni ────▶ YouTube / Vimeo / Drive / altri siti
```

## Ruoli e accessi

| Chi | Come entra | Cosa fa |
|---|---|---|
| Gestore piattaforma (admin) | account da `.env` (`SUPERADMIN_*`) | crea, rinomina ed elimina le scuole, invita gli insegnanti, gestisce membri e corsi di tutte le scuole |
| Insegnante | codice invito (ruolo insegnante) | crea corsi, aggiunge/modifica lezioni, vede e rimuove gli iscritti |
| Studente | codice della scuola o invito | vede solo i corsi che gli assegna l'insegnante |

- Il codice invito è **monouso** e scade dopo `INVITE_VALID_DAYS` giorni (default 14).
- Ogni scuola ha un **codice della scuola** (8 caratteri). Insegnanti e gestore lo vedono da
  **Studenti** → icona della chiave: si copia, si manda su WhatsApp o si **rigenera** (il vecchio
  smette di funzionare, chi è già dentro resta). Chi entra con il codice non ha corsi: compare in
  Studenti con "Nessun corso: assegnane uno" e l'insegnante gli assegna i corsi. I corsi non
  hanno più un codice.
- Una persona può far parte di **più scuole** (come studente, insegnante o tutti e due). In alto
  c'è il **selettore della scuola**: Corsi, Studenti e Profilo mostrano solo la scuola scelta, e il
  menu cambia in base al ruolo in quella scuola. Documenti, scadenze e abbonamento sono
  **separati per scuola**: ognuna chiede i suoi documenti e li convalidano solo i suoi
  insegnanti. Per comodità lo studente può usare **"Usa un file già caricato"** (per esempio lo
  stesso certificato già dato a un'altra scuola): il file viene copiato e la nuova scuola lo
  convalida per conto suo. Il gestore vede sempre tutte le scuole.
- L'admin è solo il gestore della piattaforma (i proprietari dell'app): non si possono creare
  admin di scuola né dall'app né con gli inviti. Gli admin di scuola di versioni precedenti
  diventano insegnanti al primo avvio.
- Menu in basso: **Corsi** e **Profilo** per tutti, **Studenti** per insegnanti e gestore,
  **Scuole** solo per il gestore. Nei Corsi il gestore vede tutte le scuole, anche quelle senza
  corsi, con i loro corsi.
- **Studenti**: tutti gli studenti della scuola (per il gestore di tutte le scuole, divisi per
  scuola), con ricerca per nome o email. Toccando uno studente si vedono i corsi della scuola
  con una spunta: spuntare lo iscrive, togliere la spunta lo toglie dal corso.
  In fondo alla scheda, **Togli dalla scuola** (insegnanti e gestore, con conferma): lo studente
  esce da tutti i corsi della scuola e vengono cancellati abbonamento e documenti caricati per
  quella scuola. L'account resta (e le altre scuole non cambiano). Gli insegnanti possono
  togliere solo studenti; gli insegnanti li toglie il gestore.
- **Documenti**: il gestore sceglie, per ogni scuola, quali documenti chiedere (scheda della
  scuola → "Documenti richiesti"; ogni nuova scuola parte con il certificato medico,
  obbligatorio e con scadenza). Lo studente li carica dal **Profilo** (foto o PDF, max 20 MB):
  ❗ da caricare → ⚠️ in attesa di convalida → ✅ valido fino al giorno indicato; possono anche
  essere rifiutati (con motivo) o scaduti, e allora vanno ricaricati. Insegnanti e gestore li
  convalidano dalla scheda dello studente (sezione **Studenti**), inserendo la data di scadenza.
  I documenti mancanti non bloccano le lezioni: c'è solo l'avviso (pallino sul Profilo). I file
  stanno in `MEDIA_DIR/documents` e si aprono solo con un link a scadenza, per lo studente
  stesso, gli insegnanti della scuola e il gestore.
- **Controllo automatico dei documenti** (facoltativo, con `ANTHROPIC_API_KEY` in `.env`): appena
  lo studente carica un documento, Claude (modello `claude-opus-5-5`) lo legge e:
  - se è il documento giusto, leggibile, intestato allo studente e non scaduto lo **convalida**
    con la data di scadenza (per il certificato medico sportivo senza scadenza scritta: 12 mesi
    dal rilascio, segnalato nella nota);
  - se è scaduto, illeggibile o non è il documento richiesto lo **rifiuta** con il motivo;
  - se ha dubbi (nome diverso, scadenza non trovata, servizio non raggiungibile) lo lascia
    **in attesa** con una nota per l'insegnante, che decide a mano.

  Insegnanti e gestore possono sempre riconvalidare o rifiutare. I file vengono inviati ad
  Anthropic solo per la lettura: va indicato nell'informativa privacy della scuola. Costo
  indicativo: pochi centesimi di dollaro per documento.
- **Abbonamento**: dalla scheda dello studente l'insegnante imposta "abilitato fino al" (+1 mese,
  +3 mesi, +1 anno, una data o senza scadenza), per scuola. Le lezioni con data successiva
  restano visibili con un lucchetto ma non si aprono; quelle precedenti restano disponibili.
- **Lezioni dall'iscrizione**: lo studente vede solo le lezioni con data dal giorno in cui è stato
  iscritto al corso; quelle precedenti non compaiono. L'insegnante può cambiare la data per
  ogni studente e corso (scheda dello studente → "dal gg/mm/aaaa", oppure scheda Studenti del
  corso). Per chi era già iscritto vale la data in cui si era iscritto.
- **Nuovo studente** (sezione **Studenti**, insegnanti e gestore): nome, email, corsi, da quando
  vede le lezioni e abbonamento. Allo studente arriva un'email con un link e un codice: aprendo
  il link trova la registrazione già compilata e sceglie solo la password (il codice vale
  `INVITE_VALID_DAYS` giorni e solo con quell'email). Finché non si registra compare in
  "In attesa di registrazione", da dove si può reinviare l'email, copiare il codice, mandarlo
  su WhatsApp o annullare. Se l'email ha già un account non si registra di nuovo: nell'app
  trova "La scuola X ti ha invitato" con **Accetta** / **Rifiuta** (e il link dell'email lo porta
  all'accesso). Se è già studente di quella scuola viene solo aggiunto ai nuovi corsi.
  Senza email configurata l'invito si crea lo stesso e il codice si condivide a mano.
- Dal corso, scheda **Studenti** → **Aggiungi studenti**: si scelgono con le spunte (anche
  "Seleziona tutti") gli studenti della scuola non ancora iscritti e si aggiungono insieme.
  Lo studente entra nella scuola con il codice della scuola: i corsi li assegna l'insegnante.
- Il gestore non ha ruoli nelle singole scuole (non accetta inviti né si iscrive ai corsi): il
  Profilo mostra solo "Gestore della piattaforma".
- Il Profilo non ha inviti né iscrizioni: il codice invito si usa in registrazione, il codice
  della scuola in registrazione o con **Entra in una scuola** (studenti). Per mettere un insegnante in un'altra
  scuola, o promuovere uno studente, il gestore usa **Scuole**. Gli studenti non possono lasciare
  un corso da soli: li rimuove l'insegnante.
- Gli insegnanti di una scuola gestiscono (ed eliminano) tutti i corsi di quella scuola.
- Eliminare una scuola chiede di riscriverne il nome: cancella corsi, lezioni e video caricati.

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

### Email degli inviti (Gmail)

Nella prova in rete locale basta `./prova.sh email`: chiede indirizzo Gmail, password per le app
(non si vede mentre la scrivi) e nome del mittente, li salva in `.env` (leggibile solo da te) e
riavvia l'API. Poi `./prova.sh prova-email` manda un'email di prova. Sul server vero:

1. Sull'account Google che spedisce le email attiva la **Verifica in due passaggi**.
2. Account Google → Sicurezza → **Password per le app**: creane una (16 lettere).
3. In `.env` metti `SMTP_USER=indirizzo@gmail.com`, `SMTP_PASSWORD=` la password per le app
   (non la password normale) e `PUBLIC_URL=https://<DOMAIN>`, poi `docker compose up -d`.

Gmail spedisce fino a circa 500 email al giorno; i messaggi possono finire nello spam,
per questo l'app mostra sempre anche il codice da condividere.

### Primo utilizzo

1. Nell'app accedi con `SUPERADMIN_EMAIL` / `SUPERADMIN_PASSWORD`.
2. Sezione **Scuole** (menu in basso) → **Nuova scuola**, apri la scuola → **Invita insegnante**:
   dai il codice all'insegnante (dai tre puntini della scuola puoi rinominarla o eliminarla).
3. L'insegnante si registra con il codice invito.
4. L'insegnante (o il gestore) crea un corso (**Nuovo corso**) e aggiunge le lezioni con **Nuova lezione**.
5. Da **Studenti** → icona della chiave condivide il **codice della scuola**: gli studenti si
   registrano con quel codice (o dopo, con **Entra in una scuola**), oppure l'insegnante li
   registra da **Studenti** → **Nuovo studente** e arriva loro l'email.
6. L'insegnante assegna i corsi agli studenti (da Studenti, o dal corso → **Aggiungi studenti**).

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

- Il certificato medico è un dato sanitario (GDPR, art. 9): prima dell'uso reale serve
  un'informativa privacy per gli studenti e una regola su quanto tenere i documenti scaduti.
  L'app non cancella ancora da sola i documenti vecchi.

- I video caricati non vengono ricompressi: conviene caricarli già in mp4 (H.264) a una
  risoluzione ragionevole.
- Nessun recupero password via email (il gestore può rimuovere e reinvitare).
- Nessun limite ai tentativi di login.
- Nessuna notifica push per le nuove lezioni.
