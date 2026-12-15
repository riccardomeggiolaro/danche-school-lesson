"""L'insegnante registra uno studente: gli arriva un'email con il codice per
completare l'iscrizione (password ecc.)."""

from datetime import date, datetime, timedelta, timezone

from fastapi import APIRouter, Depends, HTTPException, Query, Request, Response, status
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from ..config import get_settings
from ..db import get_db
from ..deps import current_user, require_school_role
from ..mailer import MailError, send_mail
from ..models import (
    STAFF_ROLES,
    Course,
    Enrollment,
    Invite,
    Membership,
    Role,
    School,
    StudentInvite,
    User,
)
from ..schemas import (
    AccountLookupOut,
    InviteLookupOut,
    MyStudentInviteOut,
    NewStudentIn,
    NewStudentOut,
    StudentInviteOut,
)
from ..security import normalize_code, random_code

router = APIRouter(tags=["studenti"])


def _aware(d: datetime) -> datetime:
    return d if d.tzinfo else d.replace(tzinfo=timezone.utc)  # SQLite non conserva il fuso


def base_url(request: Request) -> str:
    """Indirizzo dell'app per i link nelle email."""
    configured = get_settings().public_url.strip().rstrip("/")
    if configured:
        return configured
    proto = request.headers.get("x-forwarded-proto", request.url.scheme)
    host = request.headers.get("x-forwarded-host") or request.headers.get("host") or request.url.netloc
    return f"{proto}://{host}"


def invite_link(base: str, code: str) -> str:
    return f"{base}/?invito={code}"


def _has_account(db: Session, email: str) -> bool:
    return db.scalar(select(User.id).where(func.lower(User.email) == email.lower())) is not None


def _out(inv: StudentInvite, base: str, existing: bool = False) -> StudentInviteOut:
    return StudentInviteOut(
        id=inv.id,
        school_id=inv.school_id,
        name=inv.name,
        email=inv.email,
        code=inv.code,
        course_ids=inv.course_id_list,
        visible_from=inv.visible_from,
        active_until=inv.active_until,
        expires_at=inv.expires_at,
        expired=_aware(inv.expires_at) < datetime.now(timezone.utc),
        email_sent_at=inv.email_sent_at,
        link=invite_link(base, inv.code),
        existing_account=existing,
    )


def _courses(db: Session, school_id: int, ids: list[int]) -> list[Course]:
    courses = list(db.scalars(select(Course).where(Course.id.in_(ids), Course.school_id == school_id)))
    if len(courses) != len(set(ids)):
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "Corso non trovato in questa scuola")
    return sorted(courses, key=lambda c: c.name.lower())


def enroll_student(
    db: Session, user: User, school_id: int, course_ids: list[int],
    visible_from: date | None, active_until: date | None,
) -> None:
    """Rende l'utente studente della scuola e lo iscrive ai corsi."""
    if user.is_superadmin:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "È il gestore della piattaforma")
    m = db.scalar(
        select(Membership).where(Membership.user_id == user.id, Membership.school_id == school_id)
    )
    if m is None:
        m = Membership(user_id=user.id, school_id=school_id, role=Role.student)
        db.add(m)
    elif m.role != Role.student:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "È già insegnante di questa scuola")
    if active_until is not None:
        m.active_until = active_until
    since = visible_from or date.today()
    for cid in course_ids:
        if db.get(Course, cid) is None:  # corso eliminato nel frattempo
            continue
        e = db.scalar(
            select(Enrollment).where(Enrollment.user_id == user.id, Enrollment.course_id == cid)
        )
        if e is None:
            db.add(Enrollment(user_id=user.id, course_id=cid, visible_from=since))


def find_student_invite(db: Session, code: str) -> StudentInvite | None:
    inv = db.scalar(select(StudentInvite).where(StudentInvite.code == normalize_code(code)))
    if inv is None:
        return None
    if _aware(inv.expires_at) < datetime.now(timezone.utc):
        raise HTTPException(
            status.HTTP_400_BAD_REQUEST, "Invito scaduto: chiedi alla scuola di rimandarlo"
        )
    return inv


def use_student_invite(db: Session, user: User, inv: StudentInvite) -> None:
    if user.email.lower() != inv.email.lower():
        raise HTTPException(
            status.HTTP_400_BAD_REQUEST,
            f"Questo invito è per {inv.email}: registrati con quell'indirizzo",
        )
    enroll_student(db, user, inv.school_id, inv.course_id_list, inv.visible_from, inv.active_until)
    db.delete(inv)


def _mail_invite(
    inv: StudentInvite, school: School, courses: list[Course], teacher: User, base: str,
    existing: bool = False,
) -> None:
    exp = _aware(inv.expires_at).strftime("%d/%m/%Y")
    corsi = ", ".join(c.name for c in courses)
    if existing:
        send_mail(
            inv.email,
            f"{school.name} ti ha invitato",
            f"Ciao {inv.name},\n\n"
            f"{teacher.name} ti ha invitato a {school.name} per: {corsi}.\n\n"
            f"Hai già un account con questo indirizzo: apri l'app Lezioni (o questo link "
            f"{invite_link(base, inv.code)}), accedi e tocca \"Accetta\".\n\n"
            f"L'invito vale fino al {exp}.\n",
        )
        return
    send_mail(
        inv.email,
        f"Completa l'iscrizione a {school.name}",
        f"Ciao {inv.name},\n\n"
        f"{teacher.name} ti ha iscritto a {school.name} per: {corsi}.\n\n"
        f"Per completare l'iscrizione apri questo link e scegli una password:\n"
        f"{invite_link(base, inv.code)}\n\n"
        f"Oppure apri l'app Lezioni, tocca \"Registrati\" e inserisci il codice {inv.code} "
        f"usando questo indirizzo email ({inv.email}).\n\n"
        f"Il codice vale fino al {exp}.\n",
    )


def _send(db: Session, inv: StudentInvite, school: School, teacher: User, base: str) -> tuple[bool, str | None]:
    try:
        _mail_invite(inv, school, _courses(db, school.id, inv.course_id_list), teacher, base,
                     _has_account(db, inv.email))
    except MailError as e:
        return False, str(e)
    inv.email_sent_at = datetime.now(timezone.utc)
    return True, None


@router.post("/schools/{school_id}/students", response_model=NewStudentOut, status_code=201)
def new_student(
    school_id: int, data: NewStudentIn, request: Request,
    user: User = Depends(current_user), db: Session = Depends(get_db),
):
    school = db.get(School, school_id)
    if school is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Scuola non trovata")
    require_school_role(db, user, school_id, *STAFF_ROLES)
    courses = _courses(db, school_id, data.course_ids)
    email = data.email.lower()
    base = base_url(request)

    existing = db.scalar(select(User).where(func.lower(User.email) == email))
    member = None if existing is None else db.scalar(
        select(Membership).where(Membership.user_id == existing.id, Membership.school_id == school_id)
    )
    if existing is not None and existing.is_superadmin:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "È il gestore della piattaforma")
    if member is not None and member.role != Role.student:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "È già insegnante di questa scuola")
    if existing is not None and member is not None:
        # È già studente della scuola: lo aggiungiamo ai corsi e lo avvisiamo.
        enroll_student(db, existing, school_id, data.course_ids, data.visible_from, data.active_until)
        db.commit()
        try:
            send_mail(
                existing.email,
                f"Sei iscritto a {school.name}",
                f"Ciao {existing.name},\n\n{user.name} ti ha iscritto a {school.name} per: "
                f"{', '.join(c.name for c in courses)}.\n\nApri l'app Lezioni per vedere le lezioni: {base}\n",
            )
            return NewStudentOut(status="enrolled", email_sent=True)
        except MailError as e:
            return NewStudentOut(status="enrolled", email_sent=False, email_error=str(e))

    # Un invito per email e scuola: se c'è già lo aggiorniamo.
    inv = db.scalar(
        select(StudentInvite).where(
            StudentInvite.school_id == school_id, func.lower(StudentInvite.email) == email
        )
    )
    if inv is None:
        while True:
            code = random_code(10)
            if not db.scalar(select(StudentInvite.id).where(StudentInvite.code == code)):
                break
        inv = StudentInvite(school_id=school_id, email=email, code=code)
        db.add(inv)
    # Chi ha già un account tiene il suo nome.
    inv.name = existing.name if existing is not None else data.name.strip()
    inv.course_ids = ",".join(str(c.id) for c in courses)
    inv.visible_from = data.visible_from or date.today()
    inv.active_until = data.active_until
    inv.expires_at = datetime.now(timezone.utc) + timedelta(days=get_settings().invite_valid_days)
    inv.created_by_id = user.id
    db.flush()
    sent, error = _send(db, inv, school, user, base)
    db.commit()
    return NewStudentOut(
        status="invited", email_sent=sent, email_error=error,
        invite=_out(inv, base, existing is not None),
    )


@router.get("/schools/{school_id}/account-lookup", response_model=AccountLookupOut)
def account_lookup(
    school_id: int, email: str = Query(min_length=3, max_length=255),
    user: User = Depends(current_user), db: Session = Depends(get_db),
):
    """L'insegnante scrive l'email: se ha già un account precompiliamo il nome."""
    require_school_role(db, user, school_id, *STAFF_ROLES)
    found = db.scalar(select(User).where(func.lower(User.email) == email.strip().lower()))
    if found is None:
        return AccountLookupOut(exists=False)
    role = None
    if found.is_superadmin:
        role = Role.admin.value
    else:
        m = db.scalar(select(Membership).where(
            Membership.user_id == found.id, Membership.school_id == school_id))
        role = m.role.value if m else None
    return AccountLookupOut(exists=True, name=found.name, role_here=role)


@router.get("/schools/{school_id}/student-invites", response_model=list[StudentInviteOut])
def list_student_invites(
    school_id: int, request: Request,
    user: User = Depends(current_user), db: Session = Depends(get_db),
):
    require_school_role(db, user, school_id, *STAFF_ROLES)
    base = base_url(request)
    invites = db.scalars(
        select(StudentInvite).where(StudentInvite.school_id == school_id).order_by(StudentInvite.name)
    )
    invites = list(invites)
    emails = {i.email.lower() for i in invites}
    known = set(db.scalars(select(func.lower(User.email)).where(func.lower(User.email).in_(emails))))
    return [_out(i, base, i.email.lower() in known) for i in invites]


def _invite(db: Session, user: User, invite_id: int) -> StudentInvite:
    inv = db.get(StudentInvite, invite_id)
    if inv is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Invito non trovato")
    require_school_role(db, user, inv.school_id, *STAFF_ROLES)
    return inv


@router.post("/student-invites/{invite_id}/resend", response_model=NewStudentOut)
def resend(
    invite_id: int, request: Request,
    user: User = Depends(current_user), db: Session = Depends(get_db),
):
    """Rimanda l'email e rinnova la scadenza del codice."""
    inv = _invite(db, user, invite_id)
    inv.expires_at = datetime.now(timezone.utc) + timedelta(days=get_settings().invite_valid_days)
    base = base_url(request)
    sent, error = _send(db, inv, inv.school, user, base)
    db.commit()
    return NewStudentOut(
        status="invited", email_sent=sent, email_error=error,
        invite=_out(inv, base, _has_account(db, inv.email)),
    )


@router.delete("/student-invites/{invite_id}", status_code=204)
def cancel(invite_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    db.delete(_invite(db, user, invite_id))
    db.commit()
    return Response(status_code=204)


@router.get("/student-invites/lookup", response_model=InviteLookupOut)
def lookup(code: str = Query(min_length=4, max_length=32), db: Session = Depends(get_db)):
    """Per precompilare la registrazione: nome, email e corsi dell'invito.
    Riconosce anche gli inviti da insegnante, per dire a chi li usa che ruolo avrà."""
    inv = find_student_invite(db, code)
    if inv is None:
        teacher = db.scalar(select(Invite).where(Invite.code == normalize_code(code)))
        if teacher is not None and teacher.used_at is None and \
                _aware(teacher.expires_at) >= datetime.now(timezone.utc):
            return InviteLookupOut(
                role=teacher.role.value, school_name=teacher.school.name,
                name=teacher.name, email=teacher.email,
                existing_account=_has_account(db, teacher.email) if teacher.email else False,
            )
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Invito non trovato")
    courses = db.scalars(select(Course).where(Course.id.in_(inv.course_id_list)).order_by(Course.name))
    return InviteLookupOut(
        name=inv.name, email=inv.email, school_name=inv.school.name,
        course_names=[c.name for c in courses],
        existing_account=_has_account(db, inv.email),
    )


# --- lato studente con un account: accetta o rifiuta ----------------------

def _my_invites(db: Session, user: User) -> list[StudentInvite]:
    now = datetime.now(timezone.utc)
    rows = db.scalars(
        select(StudentInvite)
        .where(func.lower(StudentInvite.email) == user.email.lower())
        .order_by(StudentInvite.created_at)
    )
    return [i for i in rows if _aware(i.expires_at) >= now]


def _mine(db: Session, user: User, invite_id: int) -> StudentInvite:
    inv = next((i for i in _my_invites(db, user) if i.id == invite_id), None)
    if inv is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Invito non trovato o scaduto")
    return inv


@router.get("/me/student-invites", response_model=list[MyStudentInviteOut])
def my_invites(user: User = Depends(current_user), db: Session = Depends(get_db)):
    out = []
    for inv in _my_invites(db, user):
        courses = db.scalars(
            select(Course.name).where(Course.id.in_(inv.course_id_list)).order_by(Course.name)
        )
        teacher = db.get(User, inv.created_by_id) if inv.created_by_id else None
        out.append(MyStudentInviteOut(
            id=inv.id, school_id=inv.school_id, school_name=inv.school.name,
            course_names=list(courses), invited_by=teacher.name if teacher else "",
            expires_at=inv.expires_at,
        ))
    return out


@router.post("/me/student-invites/{invite_id}/accept", status_code=204)
def accept(invite_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    use_student_invite(db, user, _mine(db, user, invite_id))
    db.commit()
    return Response(status_code=204)


@router.post("/me/student-invites/{invite_id}/decline", status_code=204)
def decline(invite_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    db.delete(_mine(db, user, invite_id))
    db.commit()
    return Response(status_code=204)
