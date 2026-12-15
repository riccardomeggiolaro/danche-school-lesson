from datetime import datetime, timedelta, timezone

from fastapi import APIRouter, Depends, HTTPException, Request, Response, status
from sqlalchemy import delete, func, select
from sqlalchemy.orm import Session

from ..config import get_settings
from ..db import get_db
from ..deps import current_user, require_school_role, require_superadmin
from ..mailer import MailError, send_mail
from ..media import delete_documents, delete_videos
from ..models import (
    STAFF_ROLES,
    Course,
    DocumentType,
    Enrollment,
    Invite,
    Lesson,
    Membership,
    Role,
    School,
    StudentDocument,
    User,
    default_document_type,
)
from ..schemas import InviteIn, InviteOut, MemberOut, NewInviteOut, RoleIn, SchoolIn, SchoolOut
from ..security import random_code
from .student_invites import base_url, invite_link

router = APIRouter(tags=["scuole"])


def _school(db: Session, school_id: int) -> School:
    school = db.get(School, school_id)
    if school is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Scuola non trovata")
    return school


@router.get("/schools", response_model=list[SchoolOut])
def list_schools(user: User = Depends(current_user), db: Session = Depends(get_db)):
    q = select(School).order_by(School.name)
    if not user.is_superadmin:
        q = q.join(Membership).where(Membership.user_id == user.id)
    return db.scalars(q).all()


@router.post("/schools", response_model=SchoolOut, status_code=201)
def create_school(
    data: SchoolIn, _: User = Depends(require_superadmin), db: Session = Depends(get_db)
):
    school = School(name=data.name.strip())
    db.add(school)
    db.flush()
    db.add(default_document_type(school.id))
    db.commit()
    return school


@router.patch("/schools/{school_id}", response_model=SchoolOut)
def rename_school(
    school_id: int, data: SchoolIn,
    _: User = Depends(require_superadmin), db: Session = Depends(get_db),
):
    school = _school(db, school_id)
    school.name = data.name.strip()
    db.commit()
    return school


@router.delete("/schools/{school_id}", status_code=204)
def delete_school(
    school_id: int, _: User = Depends(require_superadmin), db: Session = Depends(get_db)
):
    school = _school(db, school_id)
    files = db.scalars(
        select(Lesson.video_file).join(Course).where(Course.school_id == school.id)
    ).all()
    doc_files = db.scalars(
        select(StudentDocument.file)
        .join(DocumentType)
        .where(DocumentType.school_id == school.id)
    ).all()
    db.delete(school)
    db.commit()
    delete_videos(files)
    delete_documents(doc_files)
    return Response(status_code=204)


# --- membri -------------------------------------------------------------

@router.get("/schools/{school_id}/members", response_model=list[MemberOut])
def list_members(school_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    _school(db, school_id)
    require_school_role(db, user, school_id, Role.admin)
    rows = db.execute(
        select(User.id, User.name, User.email, Membership.role)
        .join(Membership, Membership.user_id == User.id)
        .where(Membership.school_id == school_id)
        .order_by(Membership.role, User.name)
    ).all()
    return [MemberOut(user_id=r[0], name=r[1], email=r[2], role=r[3]) for r in rows]


def _membership(db: Session, school_id: int, user_id: int) -> Membership:
    m = db.scalar(
        select(Membership).where(Membership.school_id == school_id, Membership.user_id == user_id)
    )
    if m is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Utente non presente nella scuola")
    return m


@router.put("/schools/{school_id}/members/{user_id}", response_model=MemberOut)
def change_role(
    school_id: int, user_id: int, data: RoleIn,
    user: User = Depends(current_user), db: Session = Depends(get_db),
):
    require_school_role(db, user, school_id, Role.admin)
    m = _membership(db, school_id, user_id)
    m.role = data.role
    db.commit()
    return MemberOut(user_id=m.user.id, name=m.user.name, email=m.user.email, role=m.role)


@router.delete("/schools/{school_id}/members/{user_id}", status_code=204)
def remove_member(
    school_id: int, user_id: int,
    user: User = Depends(current_user), db: Session = Depends(get_db),
):
    """Toglie una persona dalla scuola: corsi, abbonamento e documenti di quella
    scuola. Gli insegnanti possono togliere solo gli studenti."""
    role = require_school_role(db, user, school_id, *STAFF_ROLES)
    m = _membership(db, school_id, user_id)
    if role != Role.admin and m.role != Role.student:
        raise HTTPException(
            status.HTTP_403_FORBIDDEN, "Gli insegnanti possono togliere solo gli studenti"
        )
    # Documenti chiesti da questa scuola (dati sanitari: non servono più).
    type_ids = select(DocumentType.id).where(DocumentType.school_id == school_id)
    docs = list(db.scalars(select(StudentDocument).where(
        StudentDocument.user_id == user_id, StudentDocument.doc_type_id.in_(type_ids))))
    files = [d.file for d in docs]
    for d in docs:
        db.delete(d)
    course_ids = select(Course.id).where(Course.school_id == school_id)
    db.execute(
        delete(Enrollment).where(
            Enrollment.user_id == user_id, Enrollment.course_id.in_(course_ids)
        )
    )
    db.delete(m)
    db.commit()
    delete_documents(files)
    return Response(status_code=204)


# --- inviti -------------------------------------------------------------
# Come per gli studenti: il gestore scrive nome ed email, all'insegnante arriva
# un'email con il link; chi ha già un account accetta l'invito nell'app.

def _aware(d: datetime) -> datetime:
    return d if d.tzinfo else d.replace(tzinfo=timezone.utc)  # SQLite non conserva il fuso


def _has_account(db: Session, email: str) -> bool:
    return bool(email) and db.scalar(
        select(User.id).where(func.lower(User.email) == email.lower())
    ) is not None


def _invite_out(inv: Invite, base: str, existing: bool = False) -> InviteOut:
    return InviteOut(
        id=inv.id, school_id=inv.school_id, role=inv.role, code=inv.code, note=inv.note,
        name=inv.name, email=inv.email, expires_at=inv.expires_at,
        expired=_aware(inv.expires_at) < datetime.now(timezone.utc),
        used_at=inv.used_at, email_sent_at=inv.email_sent_at,
        link=invite_link(base, inv.code), existing_account=existing,
    )


def _mail_invite(inv: Invite, school: School, by: User, base: str, existing: bool) -> None:
    exp = _aware(inv.expires_at).strftime("%d/%m/%Y")
    ruolo = "insegnante" if inv.role == Role.teacher else "amministratore"
    if existing:
        send_mail(
            inv.email,
            f"{school.name} ti ha invitato come {ruolo}",
            f"Ciao {inv.name},\n\n"
            f"{by.name} ti ha invitato come {ruolo} a {school.name}.\n\n"
            f"Hai già un account con questo indirizzo: apri l'app Lezioni (o questo link "
            f"{invite_link(base, inv.code)}), accedi e tocca \"Accetta\".\n\n"
            f"L'invito vale fino al {exp}.\n",
        )
        return
    send_mail(
        inv.email,
        f"Entra in {school.name} come {ruolo}",
        f"Ciao {inv.name},\n\n"
        f"{by.name} ti ha invitato come {ruolo} a {school.name}.\n\n"
        f"Per creare il tuo account apri questo link e scegli una password:\n"
        f"{invite_link(base, inv.code)}\n\n"
        f"Oppure apri l'app Lezioni, tocca \"Registrati\" e inserisci il codice {inv.code} "
        f"usando questo indirizzo email ({inv.email}).\n\n"
        f"Il codice vale fino al {exp}.\n",
    )


def _send(db: Session, inv: Invite, by: User, base: str) -> tuple[bool, str | None]:
    try:
        _mail_invite(inv, inv.school, by, base, _has_account(db, inv.email))
    except MailError as e:
        return False, str(e)
    inv.email_sent_at = datetime.now(timezone.utc)
    return True, None


@router.get("/schools/{school_id}/invites", response_model=list[InviteOut])
def list_invites(
    school_id: int, request: Request,
    user: User = Depends(current_user), db: Session = Depends(get_db),
):
    _school(db, school_id)
    require_school_role(db, user, school_id, Role.admin)
    base = base_url(request)
    invites = list(db.scalars(
        select(Invite).where(Invite.school_id == school_id).order_by(Invite.created_at.desc())
    ))
    emails = {i.email.lower() for i in invites if i.email}
    known = set(db.scalars(select(func.lower(User.email)).where(func.lower(User.email).in_(emails))))
    return [_invite_out(i, base, i.email.lower() in known) for i in invites]


@router.post("/schools/{school_id}/invites", response_model=NewInviteOut, status_code=201)
def create_invite(
    school_id: int, data: InviteIn, request: Request,
    user: User = Depends(current_user), db: Session = Depends(get_db),
):
    school = _school(db, school_id)
    require_school_role(db, user, school_id, Role.admin)
    email = data.email.lower()
    existing = db.scalar(select(User).where(func.lower(User.email) == email))
    if existing is not None:
        if existing.is_superadmin:
            raise HTTPException(status.HTTP_400_BAD_REQUEST, "È il gestore della piattaforma")
        m = db.scalar(select(Membership).where(
            Membership.user_id == existing.id, Membership.school_id == school_id))
        if m is not None:
            raise HTTPException(
                status.HTTP_400_BAD_REQUEST,
                "È già studente di questa scuola" if m.role == Role.student
                else "È già insegnante di questa scuola",
            )

    # Un invito in attesa per email e scuola: se c'è già lo aggiorniamo.
    inv = db.scalar(select(Invite).where(
        Invite.school_id == school_id, func.lower(Invite.email) == email, Invite.used_at.is_(None)))
    if inv is None:
        while True:
            code = random_code(10)
            if not db.scalar(select(Invite.id).where(Invite.code == code)):
                break
        inv = Invite(school_id=school_id, email=email, code=code)
        db.add(inv)
    # Chi ha già un account tiene il suo nome.
    inv.name = existing.name if existing is not None else data.name.strip()
    inv.role = data.role
    inv.note = data.note.strip()
    inv.created_by_id = user.id
    inv.expires_at = datetime.now(timezone.utc) + timedelta(days=get_settings().invite_valid_days)
    db.flush()
    db.refresh(inv)
    base = base_url(request)
    sent, error = _send(db, inv, user, base)
    db.commit()
    return NewInviteOut(email_sent=sent, email_error=error,
                        invite=_invite_out(inv, base, existing is not None))


def _invite(db: Session, user: User, invite_id: int) -> Invite:
    invite = db.get(Invite, invite_id)
    if invite is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Invito non trovato")
    require_school_role(db, user, invite.school_id, Role.admin)
    return invite


@router.post("/invites/{invite_id}/resend", response_model=NewInviteOut)
def resend_invite(
    invite_id: int, request: Request,
    user: User = Depends(current_user), db: Session = Depends(get_db),
):
    """Rimanda l'email e rinnova la scadenza del codice."""
    inv = _invite(db, user, invite_id)
    if inv.used_at is not None:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "Invito già usato")
    if not inv.email:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "Invito senza email: creane uno nuovo")
    inv.expires_at = datetime.now(timezone.utc) + timedelta(days=get_settings().invite_valid_days)
    base = base_url(request)
    sent, error = _send(db, inv, user, base)
    db.commit()
    return NewInviteOut(email_sent=sent, email_error=error,
                        invite=_invite_out(inv, base, _has_account(db, inv.email)))


@router.delete("/invites/{invite_id}", status_code=204)
def revoke_invite(invite_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    db.delete(_invite(db, user, invite_id))
    db.commit()
    return Response(status_code=204)
