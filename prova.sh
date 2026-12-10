#!/usr/bin/env bash
# Prova in rete locale: database, API e app web sul PC, raggiungibili dal telefono.
#
#   ./prova.sh          avvia (o aggiorna) tutto e mostra gli indirizzi
#   ./prova.sh ferma    ferma tutto, i dati restano
#   ./prova.sh reset    ferma tutto e cancella i dati di prova
#   ./prova.sh log      segue i log
#   ./prova.sh stato    mostra lo stato dei servizi
#   ./prova.sh email    imposta l'invio delle email (Gmail + password per le app)
#   ./prova.sh prova-email [indirizzo]   manda un'email di prova
#
# Variabili facoltative (valgono al primo avvio, o dopo un reset, per l'account gestore):
#   PORTA=8000  SUPERADMIN_EMAIL=gestore@prova.it  SUPERADMIN_PASSWORD=password123
set -euo pipefail

cd "$(dirname "$0")"
export PORTA="${PORTA:-8000}"
EMAIL="${SUPERADMIN_EMAIL:-gestore@prova.it}"
PASSWORD="${SUPERADMIN_PASSWORD:-password123}"

grassetto=$'\e[1m'; verde=$'\e[32m'; giallo=$'\e[33m'; rosso=$'\e[31m'; fine=$'\e[0m'
errore() { echo "${rosso}✗ $*${fine}" >&2; exit 1; }
avviso() { echo "${giallo}! $*${fine}"; }

controlla_docker() {
  command -v docker >/dev/null || errore "Docker non è installato: https://docs.docker.com/engine/install/"
  docker compose version >/dev/null 2>&1 || errore "Manca il plugin 'docker compose' (pacchetto docker-compose-plugin)."
  if ! docker info >/dev/null 2>&1; then
    if [ -S /var/run/docker.sock ] && [ ! -w /var/run/docker.sock ]; then
      errore "Il tuo utente non può usare Docker: lancia con sudo, oppure 'sudo usermod -aG docker \$USER' e rientra."
    fi
    errore "Docker non è in esecuzione: 'sudo systemctl start docker'."
  fi
}

compose() { docker compose -f docker-compose.lan.yml "$@"; }

ip_lan() {
  local ip
  ip=$(ip route get 1.1.1.1 2>/dev/null | awk '{for (i=1;i<NF;i++) if ($i=="src") {print $(i+1); exit}}')
  [ -n "$ip" ] || ip=$(hostname -I 2>/dev/null | awk '{print $1}')
  echo "${ip:-IP-del-PC}"
}

attendi_server() {
  local url="http://localhost:$PORTA/api/health" secondi=0
  printf "Attendo che il server risponda"
  until curl -fs "$url" >/dev/null 2>&1; do
    secondi=$((secondi + 2))
    if [ "$secondi" -ge 300 ]; then
      echo; compose ps; errore "Il server non risponde dopo 5 minuti: guarda './prova.sh log'."
    fi
    printf "."; sleep 2
  done
  echo " ${verde}ok${fine}"
}

controlla_firewall() {
  if command -v ufw >/dev/null && sudo -n ufw status 2>/dev/null | grep -q "Status: active"; then
    if ! sudo -n ufw status | grep -qE "^$PORTA(/tcp)?\s+ALLOW"; then
      avviso "Il firewall (ufw) è attivo: per il telefono apri la porta con 'sudo ufw allow $PORTA/tcp'."
    fi
  elif command -v firewall-cmd >/dev/null && firewall-cmd --state >/dev/null 2>&1; then
    avviso "firewalld è attivo: se il telefono non si collega, 'sudo firewall-cmd --add-port=$PORTA/tcp'."
  fi
}

riepilogo() {
  local ip; ip=$(ip_lan)
  local web="http://localhost:$PORTA" tel="$ip:$PORTA"
  echo
  echo "${grassetto}Tutto avviato.${fine}"
  echo
  echo "  ${grassetto}PC${fine}        apri  $web"
  echo "  ${grassetto}Telefono${fine}  nell'app tocca \"Server\" e scrivi  ${grassetto}$tel${fine}"
  echo "            (oppure apri http://$tel nel browser del telefono)"
  if [ -f download/lezioni.apk ]; then
    echo "  ${grassetto}APK${fine}       dal telefono scarica  http://$tel/download/lezioni.apk"
  else
    echo "  ${grassetto}APK${fine}       copia lezioni.apk nella cartella download/ per scaricarlo dal telefono"
  fi
  echo
  echo "  ${grassetto}Gestore${fine}   $EMAIL / $PASSWORD"
  echo "  ${grassetto}API docs${fine}  $web/docs"
  echo
  if [ -n "$(leggi_env SMTP_USER)" ]; then
    echo "  ${grassetto}Email${fine}     inviate da $(leggi_env SMTP_USER)"
  else
    echo "  ${grassetto}Email${fine}     non configurate: ./prova.sh email"
  fi
  echo
  echo "  Telefono e PC devono essere sulla stessa Wi-Fi."
  if command -v qrencode >/dev/null; then
    if [ -f download/lezioni.apk ]; then
      echo; echo "  QR per scaricare l'APK:"
      qrencode -t ansiutf8 "http://$tel/download/lezioni.apk"
    fi
  fi
  echo "  Per fermare: ./prova.sh ferma"
}

# Scrive (o sostituisce) una riga CHIAVE="valore" nel file .env, leggibile solo da te.
imposta_env() {
  local chiave=$1 valore=$2
  touch .env; chmod 600 .env
  grep -v "^$chiave=" .env > .env.nuovo || true
  printf '%s="%s"\n' "$chiave" "$valore" >> .env.nuovo
  mv .env.nuovo .env; chmod 600 .env
}

leggi_env() { grep -E "^$1=" .env 2>/dev/null | tail -1 | cut -d= -f2- | sed 's/^"//; s/"$//'; }

configura_email() {
  echo "${grassetto}Invio delle email con Gmail${fine}"
  echo "Serve la \"password per le app\" di Google (16 lettere), non la password normale:"
  echo "  Account Google -> Sicurezza -> Verifica in due passaggi -> Password per le app"
  echo
  local utente password nome
  read -rp "Indirizzo Gmail [$(leggi_env SMTP_USER)]: " utente
  utente=${utente:-$(leggi_env SMTP_USER)}
  [[ "$utente" == *@*.* ]] || errore "Indirizzo email non valido."
  read -rsp "Password per le app (non si vede mentre scrivi; vuoto = tieni quella salvata): " password; echo
  password=${password// /}
  password=${password:-$(leggi_env SMTP_PASSWORD)}
  [ -n "$password" ] || errore "Serve la password per le app."
  [ ${#password} -eq 16 ] || avviso "La password per le app di solito ha 16 lettere: controlla."
  read -rp "Nome del mittente [$(leggi_env MAIL_FROM_NAME || true)]: " nome
  nome=${nome:-$(leggi_env MAIL_FROM_NAME)}
  imposta_env SMTP_USER "$utente"
  imposta_env SMTP_PASSWORD "$password"
  [ -z "$nome" ] || imposta_env MAIL_FROM_NAME "$nome"
  echo "${verde}✓ Salvato in .env${fine} (resta solo su questo PC, non va su GitHub)."
  if docker info >/dev/null 2>&1 && [ -n "$(compose ps -q api 2>/dev/null)" ]; then
    echo "Riavvio l'API con le nuove impostazioni..."
    compose up -d api >/dev/null
    attendi_server
  fi
  echo "Per provarla: ./prova.sh prova-email"
}

prova_email() {
  controlla_docker
  local a=${1:-$(leggi_env SMTP_USER)}
  [ -n "$a" ] || errore "Prima imposta l'email con './prova.sh email'."
  [ -n "$(compose ps -q api 2>/dev/null)" ] || errore "Il server non è avviato: './prova.sh'."
  echo "Mando un'email di prova a $a..."
  compose exec -T api python -c "
import sys
from app.mailer import MailError, send_mail
try:
    send_mail(sys.argv[1], 'Prova invio email', 'Funziona: l\'app può inviare le email agli studenti.')
except MailError as e:
    print('ERRORE:', e); sys.exit(1)
print('ok')" "$a" && echo "${verde}✓ Email inviata: controlla la casella (anche lo spam).${fine}"
}

avvia() {
  controlla_docker
  echo "Avvio database, API e app web (la prima volta ci vogliono alcuni minuti)..."
  SUPERADMIN_EMAIL="$EMAIL" SUPERADMIN_PASSWORD="$PASSWORD" compose up -d --build
  attendi_server
  controlla_firewall
  riepilogo
  if [ -z "${NO_BROWSER:-}" ] && command -v xdg-open >/dev/null && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then
    xdg-open "http://localhost:$PORTA" >/dev/null 2>&1 &
  fi
}

case "${1:-avvia}" in
  avvia|start) avvia ;;
  ferma|stop) controlla_docker; compose down ;;
  reset) controlla_docker; compose down -v; echo "Dati di prova cancellati." ;;
  log|logs) controlla_docker; compose logs -f --tail=100 ;;
  stato|status) controlla_docker; compose ps ;;
  email) configura_email ;;
  prova-email) prova_email "${2:-}" ;;
  *) sed -n '2,/^set /p' "$0" | grep '^#' | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
