"""Controllo automatico dei documenti degli studenti con Claude.

Dopo il caricamento il file viene letto da Claude, che dice se è il documento
richiesto, a chi è intestato e fino a quando vale. Il server decide poi:

- valido e intestato allo studente -> convalidato, con la data di scadenza;
- scaduto o documento sbagliato     -> rifiutato con il motivo;
- dubbio (illeggibile, nome diverso, data incerta) -> resta "in attesa" con una
  nota per l'insegnante, che decide a mano.

Funziona solo se ANTHROPIC_API_KEY è impostata; altrimenti tutto resta manuale.
"""

from __future__ import annotations

import base64
import io
import json
import logging
from dataclasses import dataclass
from datetime import date, datetime, timezone
from pathlib import Path

from .config import get_settings
from .db import SessionLocal
from .media import document_path
from .models import DocStatus, StudentDocument

log = logging.getLogger(__name__)

# Le immagini oltre questi limiti vengono ridotte prima dell'invio.
MAX_IMAGE_BYTES = 4 * 1024 * 1024
MAX_IMAGE_SIDE = 2000

IMAGE_TYPES = {".jpg": "image/jpeg", ".jpeg": "image/jpeg", ".png": "image/png", ".webp": "image/webp"}

SYSTEM = """Controlli i documenti caricati dagli studenti di una scuola (di solito di danza o \
sport) in Italia. Ricevi un file (foto o PDF) e i dati attesi: tipo di documento, nome dello \
studente, data di oggi. Rispondi solo con i dati richiesti dallo schema.

Regole:
- matches_type: il file è davvero un documento del tipo richiesto (per "Certificato medico": \
un certificato medico di idoneità all'attività sportiva, agonistica o non agonistica, firmato \
da un medico). Una ricetta, un referto o una foto di altro non lo sono.
- readable: false se il file è sfocato, tagliato o non si leggono nome e date.
- name_on_document: il nome dell'intestatario come scritto, "" se non c'è.
- name_matches: true se è la stessa persona dello studente atteso (ignora ordine \
nome/cognome, maiuscole, accenti, secondi nomi).
- issue_date, expiry_date: formato AAAA-MM-GG, "" se non presenti.
- Se la scadenza non è scritta ma c'è la data di rilascio di un certificato medico sportivo, \
in Italia vale 12 mesi: calcola expiry_date di conseguenza e metti expiry_inferred a true.
- verdict: "valid" se è il documento giusto, leggibile, intestato allo studente e (se ha una \
scadenza) non ancora scaduto oggi; "expired" se è scaduto; "wrong_document" se non è il \
documento richiesto; "unclear" in tutti gli altri casi o se hai dubbi.
- reason: una frase breve in italiano, rivolta allo studente, che spiega l'esito \
(es. "Certificato valido fino al 12/05/2027" o "La foto è sfocata: ricaricala").
Non inventare dati che non leggi nel documento."""

SCHEMA = {
    "type": "object",
    "properties": {
        "matches_type": {"type": "boolean"},
        "readable": {"type": "boolean"},
        "name_on_document": {"type": "string"},
        "name_matches": {"type": "boolean"},
        "issue_date": {"type": "string"},
        "expiry_date": {"type": "string"},
        "expiry_inferred": {"type": "boolean"},
        "verdict": {"type": "string", "enum": ["valid", "expired", "wrong_document", "unclear"]},
        "reason": {"type": "string"},
    },
    "required": [
        "matches_type", "readable", "name_on_document", "name_matches", "issue_date",
        "expiry_date", "expiry_inferred", "verdict", "reason",
    ],
    "additionalProperties": False,
}


class AiError(Exception):
    pass


@dataclass
class Check:
    """Cosa leggere e cosa aspettarsi."""

    path: Path
    doc_type: str
    has_expiry: bool
    student_name: str
    today: date


def enabled() -> bool:
    return bool(get_settings().anthropic_api_key)


def _file_block(path: Path) -> dict:
    ext = path.suffix.lower()
    data = path.read_bytes()
    if ext == ".pdf":
        return {"type": "document", "source": {
            "type": "base64", "media_type": "application/pdf",
            "data": base64.standard_b64encode(data).decode()}}
    media_type = IMAGE_TYPES.get(ext)
    if media_type is None:
        raise AiError(f"formato {ext} non gestito")
    if len(data) > MAX_IMAGE_BYTES:
        data, media_type = _shrink(data)
    return {"type": "image", "source": {
        "type": "base64", "media_type": media_type,
        "data": base64.standard_b64encode(data).decode()}}


def _shrink(data: bytes) -> tuple[bytes, str]:
    from PIL import Image, ImageOps

    img = ImageOps.exif_transpose(Image.open(io.BytesIO(data))).convert("RGB")
    img.thumbnail((MAX_IMAGE_SIDE, MAX_IMAGE_SIDE))
    out = io.BytesIO()
    img.save(out, "JPEG", quality=85)
    return out.getvalue(), "image/jpeg"


def ask_claude(check: Check) -> dict:
    """Manda il file a Claude e ritorna la risposta (dict conforme a SCHEMA)."""
    import anthropic

    settings = get_settings()
    client = anthropic.Anthropic(api_key=settings.anthropic_api_key, timeout=120.0)
    expected = (
        f"Tipo di documento richiesto: {check.doc_type}\n"
        f"Ha una scadenza: {'sì' if check.has_expiry else 'no'}\n"
        f"Studente: {check.student_name}\n"
        f"Oggi: {check.today.isoformat()}"
    )
    try:
        response = client.beta.messages.create(
            model=settings.ai_model,
            max_tokens=16000,
            betas=["server-side-fallback-2026-07-01"],
            fallbacks="default",
            output_config={
                "effort": "medium",
                "format": {"type": "json_schema", "schema": SCHEMA},
            },
            system=SYSTEM,
            messages=[{"role": "user", "content": [
                _file_block(check.path),
                {"type": "text", "text": expected},
            ]}],
        )
    except anthropic.APIStatusError as e:
        raise AiError(f"errore del servizio ({e.status_code})") from e
    except anthropic.APIConnectionError as e:
        raise AiError("servizio non raggiungibile") from e
    if response.stop_reason == "refusal":
        raise AiError("il controllo automatico ha rifiutato il file")
    if response.stop_reason == "max_tokens":
        raise AiError("risposta incompleta")
    text = next((b.text for b in response.content if b.type == "text"), "")
    try:
        return json.loads(text)
    except ValueError as e:
        raise AiError("risposta non valida") from e


def _parse(value: str) -> date | None:
    try:
        return date.fromisoformat(value) if value else None
    except ValueError:
        return None


@dataclass
class Decision:
    status: str  # DocStatus
    expires_on: date | None
    note: str


def decide(result: dict, check: Check) -> Decision:
    """Dalla lettura di Claude all'esito: convalida, rifiuto o revisione a mano."""
    reason = (result.get("reason") or "").strip()[:255]
    pending = DocStatus.pending.value
    if not result.get("matches_type") or result.get("verdict") == "wrong_document":
        return Decision(DocStatus.rejected.value, None,
                        reason or f"Non sembra un {check.doc_type.lower()}")
    if not result.get("readable"):
        return Decision(DocStatus.rejected.value, None,
                        reason or "Il file non si legge bene: ricaricalo")
    if not result.get("name_matches"):
        who = result.get("name_on_document") or "non indicato"
        return Decision(pending, None, f"Intestato a: {who}. Da controllare a mano.")
    expiry = _parse(result.get("expiry_date", ""))
    if check.has_expiry:
        if expiry is None:
            return Decision(pending, None, reason or "Scadenza non trovata: da controllare a mano.")
        if expiry < check.today:
            return Decision(DocStatus.rejected.value, None,
                            f"Scaduto il {expiry.strftime('%d/%m/%Y')}: carica quello nuovo")
    if result.get("verdict") != "valid":
        return Decision(pending, None, reason or "Da controllare a mano.")
    note = reason
    if result.get("expiry_inferred") and expiry is not None:
        note = f"Scadenza calcolata: 12 mesi dal rilascio ({expiry.strftime('%d/%m/%Y')})."
    return Decision(DocStatus.approved.value, expiry if check.has_expiry else None, note)


def review_document(doc_id: int, file_name: str) -> None:
    """Controlla il documento in background e salva l'esito.

    file_name evita di applicare l'esito se nel frattempo il file è stato sostituito.
    """
    db = SessionLocal()
    try:
        doc = db.get(StudentDocument, doc_id)
        if doc is None or doc.file != file_name or doc.status != DocStatus.pending.value:
            return
        check = Check(
            path=document_path(doc.file),
            doc_type=doc.doc_type.name,
            has_expiry=doc.doc_type.has_expiry,
            student_name=doc.user.name,
            today=date.today(),
        )
        try:
            decision = decide(ask_claude(check), check)
        except Exception as e:  # noqa: BLE001 - qualsiasi errore: resta manuale
            log.warning("controllo automatico del documento %s non riuscito: %s", doc_id, e)
            decision = Decision(DocStatus.pending.value, None,
                                "Controllo automatico non riuscito: da controllare a mano.")
        db.refresh(doc)
        if doc.file != file_name or doc.status != DocStatus.pending.value:
            return
        doc.ai_checked_at = datetime.now(timezone.utc)
        doc.ai_note = decision.note[:500]
        if decision.status != DocStatus.pending.value:
            doc.status = decision.status
            doc.expires_on = decision.expires_on
            doc.reject_reason = decision.note[:255] if decision.status == DocStatus.rejected.value else ""
            doc.reviewed_at = doc.ai_checked_at
            doc.reviewed_by_id = None
            doc.reviewed_by_ai = True
        db.commit()
    finally:
        db.close()
