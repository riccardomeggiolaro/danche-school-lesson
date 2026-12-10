"""Documenti degli studenti (certificato medico ecc.) e abbonamento."""

import os
import shutil
from datetime import date, datetime, timedelta, timezone
from pathlib import Path

from fastapi import (
    APIRouter,
    BackgroundTasks,
    Depends,
    HTTPException,
    Query,
    Request,
    Response,
    status,
)
from fastapi.responses import FileResponse
from sqlalchemy import select
from sqlalchemy.orm import Session

from .. import ai_check
from ..db import get_db
from ..deps import current_user, require_school_role, require_superadmin, role_in_school
from ..media import (
    DOCUMENT_TYPES,
    MAX_DOCUMENT_MB,
    delete_documents,
    document_path,
    new_video_name,
)
from ..models import (
    STAFF_ROLES,
    DocStatus,
    DocumentType,
    Membership,
    Role,
    School,
    StudentDocument,
    User,
)
from ..schemas import (
    ApproveIn,
    DocSlotOut,
    DocumentOut,
    DocumentTypeIn,
    DocumentTypeOut,
    DocumentTypePatch,
    FileLinkOut,
    RejectIn,
    SchoolDocsOut,
    SubscriptionIn,
)
from ..security import check_file_token, create_file_token

router = APIRouter(tags=["documenti"])

# Quanti giorni prima della scadenza si avvisa.
EXPIRY_WARNING_DAYS = 30


def doc_state(doc: StudentDocument | None, today: date | None = None) -> str:
    today = today or date.today()
    if doc is None:
        return "missing"
    if doc.status == DocStatus.pending.value:
        return "pending"
    if doc.status == DocStatus.rejected.value:
        return "rejected"
    if doc.expires_on is not None:
        if doc.expires_on < today:
            return "expired"
        if doc.expires_on <= today + timedelta(days=EXPIRY_WARNING_DAYS):
            return "expiring"
    return "valid"


def school_types(db: Session, school_id: int) -> list[DocumentType]:
    return list(
        db.scalars(
            select(DocumentType)
            .where(DocumentType.school_id == school_id)
            .order_by(DocumentType.id)
        )
    )


def user_docs(db: Session, user_id: int, type_ids: list[int]) -> dict[int, StudentDocument]:
    if not type_ids:
        return {}
    docs = db.scalars(
        select(StudentDocument).where(
            StudentDocument.user_id == user_id, StudentDocument.doc_type_id.in_(type_ids)
        )
    )
    return {d.doc_type_id: d for d in docs}


def summarize(types: list[DocumentType], docs: dict[int, StudentDocument]) -> tuple[int, int, int]:
    """(da fare, in attesa, in scadenza) per l'elenco studenti."""
    todo = pending = expiring = 0
    for t in types:
        state = doc_state(docs.get(t.id))
        if state == "pending":
            pending += 1
        elif state == "expiring":
            expiring += 1
        elif state in ("missing", "rejected", "expired") and t.required:
            todo += 1
    return todo, pending, expiring


def _doc_out(doc: StudentDocument) -> DocumentOut:
    return DocumentOut(
        id=doc.id,
        original_name=doc.original_name,
        size=doc.size,
        uploaded_at=doc.uploaded_at,
        expires_on=doc.expires_on,
        reject_reason=doc.reject_reason,
        reviewed_at=doc.reviewed_at,
        reviewed_by_ai=doc.reviewed_by_ai,
        ai_note=doc.ai_note,
        ai_checking=(
            ai_check.enabled()
            and doc.status == DocStatus.pending.value
            and doc.ai_checked_at is None
        ),
    )


def slots_for(db: Session, user_id: int, school_id: int) -> list[DocSlotOut]:
    types = school_types(db, school_id)
    docs = user_docs(db, user_id, [t.id for t in types])
    return [
        DocSlotOut(
            type=DocumentTypeOut.model_validate(t),
            state=doc_state(docs.get(t.id)),
            document=_doc_out(docs[t.id]) if t.id in docs else None,
        )
        for t in types
    ]


def _school(db: Session, school_id: int) -> School:
    school = db.get(School, school_id)
    if school is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Scuola non trovata")
    return school


def _doc_type(db: Session, type_id: int) -> DocumentType:
    t = db.get(DocumentType, type_id)
    if t is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Tipo di documento non trovato")
    return t


def _document(db: Session, doc_id: int) -> StudentDocument:
    doc = db.get(StudentDocument, doc_id)
    if doc is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Documento non trovato")
    return doc


def _student_membership(db: Session, school_id: int, user_id: int) -> Membership:
    m = db.scalar(
        select(Membership).where(
            Membership.school_id == school_id,
            Membership.user_id == user_id,
            Membership.role == Role.student,
        )
    )
    if m is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Studente non presente nella scuola")
    return m


# --- tipi di documento (li decide il gestore) ----------------------------

@router.get("/schools/{school_id}/document-types", response_model=list[DocumentTypeOut])
def list_types(school_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    _school(db, school_id)
    require_school_role(db, user, school_id)
    return school_types(db, school_id)


@router.post(
    "/schools/{school_id}/document-types", response_model=DocumentTypeOut, status_code=201
)
def create_type(
    school_id: int, data: DocumentTypeIn,
    _: User = Depends(require_superadmin), db: Session = Depends(get_db),
):
    _school(db, school_id)
    t = DocumentType(
        school_id=school_id,
        name=data.name.strip(),
        required=data.required,
        has_expiry=data.has_expiry,
    )
    db.add(t)
    db.commit()
    return t


@router.patch("/document-types/{type_id}", response_model=DocumentTypeOut)
def update_type(
    type_id: int, data: DocumentTypePatch,
    _: User = Depends(require_superadmin), db: Session = Depends(get_db),
):
    t = _doc_type(db, type_id)
    if data.name is not None:
        t.name = data.name.strip()
    if data.required is not None:
        t.required = data.required
    if data.has_expiry is not None:
        t.has_expiry = data.has_expiry
    db.commit()
    return t


@router.delete("/document-types/{type_id}", status_code=204)
def delete_type(
    type_id: int, _: User = Depends(require_superadmin), db: Session = Depends(get_db)
):
    t = _doc_type(db, type_id)
    files = [d.file for d in t.documents]
    db.delete(t)
    db.commit()
    delete_documents(files)
    return Response(status_code=204)


# --- lato studente --------------------------------------------------------

@router.get("/me/documents", response_model=list[SchoolDocsOut])
def my_documents(user: User = Depends(current_user), db: Session = Depends(get_db)):
    """Per ogni scuola in cui l'utente è studente: abbonamento e documenti richiesti."""
    rows = db.execute(
        select(Membership, School)
        .join(School, School.id == Membership.school_id)
        .where(Membership.user_id == user.id, Membership.role == Role.student)
        .order_by(School.name)
    ).all()
    return [
        SchoolDocsOut(
            school_id=s.id,
            school_name=s.name,
            active_until=m.active_until,
            slots=slots_for(db, user.id, s.id),
        )
        for m, s in rows
    ]


@router.put("/document-types/{type_id}/mine", response_model=DocSlotOut)
async def upload_my_document(
    type_id: int,
    request: Request,
    background: BackgroundTasks,
    filename: str = Query(min_length=1, max_length=255),
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
):
    """Lo studente carica (o sostituisce) il proprio documento: il corpo è il file."""
    t = _doc_type(db, type_id)
    _student_membership(db, t.school_id, user.id)
    ext = Path(filename).suffix.lower()
    if ext not in DOCUMENT_TYPES:
        raise HTTPException(
            status.HTTP_415_UNSUPPORTED_MEDIA_TYPE,
            "Formato non supportato: carica una foto (.jpg, .png) o un PDF",
        )
    limit = MAX_DOCUMENT_MB * 1024 * 1024
    too_big = f"Il file supera il limite di {MAX_DOCUMENT_MB} MB"
    declared = request.headers.get("content-length")
    if declared and declared.isdigit() and int(declared) > limit:
        raise HTTPException(status.HTTP_413_REQUEST_ENTITY_TOO_LARGE, too_big)

    name = new_video_name(ext)
    path = document_path(name)
    size = 0
    try:
        with open(path, "wb") as f:
            async for chunk in request.stream():
                size += len(chunk)
                if size > limit:
                    raise HTTPException(status.HTTP_413_REQUEST_ENTITY_TOO_LARGE, too_big)
                f.write(chunk)
    except BaseException:
        os.remove(path)
        raise
    if size == 0:
        os.remove(path)
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "Il file è vuoto")

    return _save_upload(db, user, t, name, Path(filename).name, size, background)


def _save_upload(
    db: Session, user: User, t: DocumentType, name: str, original_name: str, size: int,
    background: BackgroundTasks,
) -> DocSlotOut:
    """Salva il file come documento dello studente per il tipo t (in attesa)."""
    doc = db.scalar(
        select(StudentDocument).where(
            StudentDocument.user_id == user.id, StudentDocument.doc_type_id == t.id
        )
    )
    old_file = None
    if doc is None:
        doc = StudentDocument(user_id=user.id, doc_type_id=t.id, file=name)
        db.add(doc)
    else:
        old_file = doc.file
    doc.file = name
    doc.original_name = original_name[:255]
    doc.size = size
    doc.status = DocStatus.pending.value
    doc.expires_on = None
    doc.reject_reason = ""
    doc.uploaded_at = datetime.now(timezone.utc)
    doc.reviewed_at = None
    doc.reviewed_by_id = None
    doc.reviewed_by_ai = False
    doc.ai_checked_at = None
    doc.ai_note = ""
    db.commit()
    delete_documents([old_file])
    if ai_check.enabled():
        background.add_task(ai_check.review_document, doc.id, doc.file)
    return DocSlotOut(
        type=DocumentTypeOut.model_validate(t), state=doc_state(doc), document=_doc_out(doc)
    )


@router.post("/document-types/{type_id}/mine/from/{doc_id}", response_model=DocSlotOut)
def reuse_my_document(
    type_id: int, doc_id: int, background: BackgroundTasks,
    user: User = Depends(current_user), db: Session = Depends(get_db),
):
    """Usa un file già caricato (per esempio per un'altra scuola): la convalida resta separata."""
    t = _doc_type(db, type_id)
    _student_membership(db, t.school_id, user.id)
    src = db.get(StudentDocument, doc_id)
    if src is None or src.user_id != user.id:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Documento non trovato")
    if src.doc_type_id == t.id:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "È già questo documento")
    name = new_video_name(Path(src.file).suffix.lower())
    shutil.copyfile(document_path(src.file), document_path(name))
    return _save_upload(db, user, t, name, src.original_name, src.size, background)


# --- lato insegnante / gestore -------------------------------------------

@router.get(
    "/schools/{school_id}/students/{user_id}/documents", response_model=SchoolDocsOut
)
def student_documents(
    school_id: int, user_id: int,
    user: User = Depends(current_user), db: Session = Depends(get_db),
):
    school = _school(db, school_id)
    require_school_role(db, user, school_id, *STAFF_ROLES)
    m = _student_membership(db, school_id, user_id)
    return SchoolDocsOut(
        school_id=school.id,
        school_name=school.name,
        active_until=m.active_until,
        slots=slots_for(db, user_id, school_id),
    )


def _review(db: Session, user: User, doc_id: int) -> StudentDocument:
    doc = _document(db, doc_id)
    require_school_role(db, user, doc.doc_type.school_id, *STAFF_ROLES)
    return doc


@router.post("/documents/{doc_id}/approve", response_model=DocSlotOut)
def approve(
    doc_id: int, data: ApproveIn,
    user: User = Depends(current_user), db: Session = Depends(get_db),
):
    doc = _review(db, user, doc_id)
    if doc.doc_type.has_expiry and data.expires_on is None:
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_ENTITY, "Indica la data di scadenza del documento"
        )
    doc.status = DocStatus.approved.value
    doc.expires_on = data.expires_on if doc.doc_type.has_expiry else None
    doc.reject_reason = ""
    doc.reviewed_at = datetime.now(timezone.utc)
    doc.reviewed_by_id = user.id
    doc.reviewed_by_ai = False
    db.commit()
    return DocSlotOut(
        type=DocumentTypeOut.model_validate(doc.doc_type),
        state=doc_state(doc),
        document=_doc_out(doc),
    )


@router.post("/documents/{doc_id}/reject", response_model=DocSlotOut)
def reject(
    doc_id: int, data: RejectIn,
    user: User = Depends(current_user), db: Session = Depends(get_db),
):
    doc = _review(db, user, doc_id)
    doc.status = DocStatus.rejected.value
    doc.expires_on = None
    doc.reject_reason = data.reason.strip()
    doc.reviewed_at = datetime.now(timezone.utc)
    doc.reviewed_by_id = user.id
    doc.reviewed_by_ai = False
    db.commit()
    return DocSlotOut(
        type=DocumentTypeOut.model_validate(doc.doc_type),
        state=doc_state(doc),
        document=_doc_out(doc),
    )


@router.get("/documents/{doc_id}/link", response_model=FileLinkOut)
def document_link(doc_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    """Link a scadenza per vedere il file: allo studente proprietario e allo staff."""
    doc = _document(db, doc_id)
    if doc.user_id != user.id and role_in_school(db, user, doc.doc_type.school_id) not in STAFF_ROLES:
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Non puoi vedere questo documento")
    token = create_file_token(user.id, "doc", doc.id)
    ext = Path(doc.file).suffix.lower()
    return FileLinkOut(
        url=f"/api/documents/{doc.id}/file?t={token}",
        content_type=DOCUMENT_TYPES.get(ext, "application/octet-stream"),
    )


@router.get("/documents/{doc_id}/file")
def document_file(doc_id: int, t: str = Query(), db: Session = Depends(get_db)):
    if not check_file_token(t, "doc", doc_id):
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Link scaduto")
    doc = _document(db, doc_id)
    path = document_path(doc.file)
    if not path.exists():
        raise HTTPException(status.HTTP_404_NOT_FOUND, "File non trovato")
    return FileResponse(
        path,
        media_type=DOCUMENT_TYPES.get(path.suffix.lower(), "application/octet-stream"),
        content_disposition_type="inline",
        headers={"Cache-Control": "private, no-store"},
    )


# --- abbonamento ----------------------------------------------------------

@router.put("/schools/{school_id}/students/{user_id}/subscription", status_code=204)
def set_subscription(
    school_id: int, user_id: int, data: SubscriptionIn,
    user: User = Depends(current_user), db: Session = Depends(get_db),
):
    """Fino a quando lo studente vede le lezioni della scuola (None = senza limite)."""
    _school(db, school_id)
    require_school_role(db, user, school_id, *STAFF_ROLES)
    m = _student_membership(db, school_id, user_id)
    m.active_until = data.active_until
    db.commit()
    return Response(status_code=204)
