from datetime import datetime, timezone

from fastapi import APIRouter, Depends, HTTPException, Response, status
from sqlalchemy import func, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from ..db import get_db
from ..deps import current_user
from ..models import Course, Enrollment, Invite, Membership, Role, School, User
from ..schemas import (
    CodeIn,
    LoginIn,
    MembershipOut,
    MeOut,
    MyInviteOut,
    RegisterIn,
    TokenOut,
)
from ..security import create_token, hash_password, normalize_code, verify_password
from .student_invites import find_student_invite, use_student_invite

router = APIRouter(tags=["auth"])


def _not_owner(user: User) -> None:
    """Il gestore vede già tutte le scuole: non entra come insegnante o studente."""
    if user.is_superadmin:
        raise HTTPException(
            status.HTTP_400_BAD_REQUEST, "Il gestore della piattaforma vede già tutte le scuole"
        )


def _find_invite(db: Session, code: str) -> Invite:
    invite = db.scalar(select(Invite).where(Invite.code == normalize_code(code)))
    if invite is None or invite.used_at is not None:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "Codice invito non valido")
    expires = invite.expires_at
    if expires.tzinfo is None:  # SQLite non conserva il fuso
        expires = expires.replace(tzinfo=timezone.utc)
    if expires < datetime.now(timezone.utc):
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "Codice invito scaduto")
    return invite


def _check_email(invite: Invite, email: str) -> None:
    """L'invito vale solo per l'indirizzo a cui è stato mandato."""
    if invite.email and invite.email.lower() != email.lower():
        raise HTTPException(
            status.HTTP_400_BAD_REQUEST,
            f"Questo invito è per {invite.email}: registrati con quell'indirizzo",
        )


def apply_invite(db: Session, user: User, invite: Invite) -> None:
    _check_email(invite, user.email)
    membership = db.scalar(
        select(Membership).where(
            Membership.user_id == user.id, Membership.school_id == invite.school_id
        )
    )
    if membership is None:
        db.add(Membership(user_id=user.id, school_id=invite.school_id, role=invite.role))
    elif membership.role == Role.student:
        # Come per gli studenti con gli insegnanti: i ruoli non si mescolano.
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "Sei già studente di questa scuola")
    invite.used_by_id = user.id
    invite.used_at = datetime.now(timezone.utc)


def enroll(db: Session, user: User, course: Course) -> None:
    membership = db.scalar(
        select(Membership).where(
            Membership.user_id == user.id, Membership.school_id == course.school_id
        )
    )
    if membership is None:
        db.add(Membership(user_id=user.id, school_id=course.school_id, role=Role.student))
    elif membership.role != Role.student:
        raise HTTPException(
            status.HTTP_400_BAD_REQUEST, "Sei già admin o insegnante di questa scuola"
        )
    already = db.scalar(
        select(Enrollment.id).where(
            Enrollment.user_id == user.id, Enrollment.course_id == course.id
        )
    )
    if already is None:
        db.add(Enrollment(user_id=user.id, course_id=course.id))


def _resolve_code(db: Session, code: str) -> tuple[str, object]:
    """Riconosce un codice: invito studente, invito insegnante o codice del corso."""
    student_invite = find_student_invite(db, code)
    if student_invite is not None:
        return "student_invite", student_invite
    invite = db.scalar(select(Invite).where(Invite.code == normalize_code(code)))
    if invite is not None:
        return "invite", _find_invite(db, code)
    course = db.scalar(select(Course).where(Course.enroll_code == normalize_code(code)))
    if course is None:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "Codice non valido")
    return "course", course


def _apply_code(db: Session, user: User, target: tuple[str, object]) -> dict:
    kind, obj = target
    if kind == "student_invite":
        course_ids = obj.course_id_list
        school_id = obj.school_id
        use_student_invite(db, user, obj)
        return {"course_id": course_ids[0] if course_ids else None, "school_id": school_id,
                "role": Role.student.value}
    if kind == "invite":
        apply_invite(db, user, obj)
        return {"course_id": None, "school_id": obj.school_id, "role": obj.role.value}
    enroll(db, user, obj)
    return {"course_id": obj.id, "school_id": obj.school_id, "role": Role.student.value}


@router.post("/auth/register", response_model=TokenOut, status_code=201)
def register(data: RegisterIn, db: Session = Depends(get_db)):
    email = data.email.lower()
    if db.scalar(select(User.id).where(func.lower(User.email) == email)):
        raise HTTPException(status.HTTP_409_CONFLICT, "Email già registrata")
    # Un solo codice: il tipo di invito decide il ruolo (insegnante o studente).
    codes = [c for c in (data.invite_code, data.course_code) if c and c.strip()]
    targets = [_resolve_code(db, c) for c in codes]
    for kind, obj in targets:
        if kind == "student_invite" and obj.email.lower() != email:
            raise HTTPException(
                status.HTTP_400_BAD_REQUEST,
                f"Questo invito è per {obj.email}: registrati con quell'indirizzo",
            )
        if kind == "invite":
            _check_email(obj, email)

    user = User(email=email, name=data.name.strip(), password_hash=hash_password(data.password))
    db.add(user)
    try:
        db.flush()
    except IntegrityError:
        db.rollback()
        raise HTTPException(status.HTTP_409_CONFLICT, "Email già registrata")
    for target in targets:
        _apply_code(db, user, target)
        db.flush()
    db.commit()
    return TokenOut(access_token=create_token(user.id))


@router.post("/auth/login", response_model=TokenOut)
def login(data: LoginIn, db: Session = Depends(get_db)):
    user = db.scalar(select(User).where(func.lower(User.email) == data.email.lower()))
    if user is None or not verify_password(data.password, user.password_hash):
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Email o password errate")
    return TokenOut(access_token=create_token(user.id))


@router.get("/me", response_model=MeOut)
def me(user: User = Depends(current_user), db: Session = Depends(get_db)):
    rows = db.execute(
        select(Membership.school_id, School.name, Membership.role, Membership.active_until)
        .join(School, School.id == Membership.school_id)
        .where(Membership.user_id == user.id)
        .order_by(School.name)
    ).all()
    return MeOut(
        id=user.id,
        email=user.email,
        name=user.name,
        is_superadmin=user.is_superadmin,
        # Il gestore non ha ruoli nelle singole scuole.
        memberships=[] if user.is_superadmin else [
            MembershipOut(
                school_id=r[0], school_name=r[1], role=r[2],
                active_until=r[3] if r[2] == Role.student else None,
            )
            for r in rows
        ],
    )


@router.post("/invites/accept", response_model=MembershipOut)
def accept_invite(data: CodeIn, user: User = Depends(current_user), db: Session = Depends(get_db)):
    _not_owner(user)
    invite = _find_invite(db, data.code)
    apply_invite(db, user, invite)
    db.commit()
    role = db.scalar(
        select(Membership.role).where(
            Membership.user_id == user.id, Membership.school_id == invite.school_id
        )
    )
    return MembershipOut(school_id=invite.school_id, school_name=invite.school.name, role=role)


@router.post("/courses/join", status_code=201)
def join_course(data: CodeIn, user: User = Depends(current_user), db: Session = Depends(get_db)):
    """Usa un codice da utente registrato: corso, invito studente o invito insegnante."""
    _not_owner(user)
    result = _apply_code(db, user, _resolve_code(db, data.code))
    db.commit()
    return result


# --- inviti da insegnante per chi ha già un account: accetta o rifiuta ----

def _my_invites(db: Session, user: User) -> list[Invite]:
    now = datetime.now(timezone.utc)
    rows = db.scalars(
        select(Invite)
        .where(func.lower(Invite.email) == user.email.lower(), Invite.used_at.is_(None))
        .order_by(Invite.created_at)
    )
    return [
        i for i in rows
        if (i.expires_at if i.expires_at.tzinfo else i.expires_at.replace(tzinfo=timezone.utc)) >= now
    ]


def _mine(db: Session, user: User, invite_id: int) -> Invite:
    inv = next((i for i in _my_invites(db, user) if i.id == invite_id), None)
    if inv is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Invito non trovato o scaduto")
    return inv


@router.get("/me/invites", response_model=list[MyInviteOut])
def my_invites(user: User = Depends(current_user), db: Session = Depends(get_db)):
    if user.is_superadmin:
        return []
    out = []
    for inv in _my_invites(db, user):
        by = db.get(User, inv.created_by_id) if inv.created_by_id else None
        out.append(MyInviteOut(
            id=inv.id, school_id=inv.school_id, school_name=inv.school.name, role=inv.role,
            invited_by=by.name if by else "", expires_at=inv.expires_at,
        ))
    return out


@router.post("/me/invites/{invite_id}/accept", status_code=204)
def accept_my_invite(invite_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    _not_owner(user)
    apply_invite(db, user, _mine(db, user, invite_id))
    db.commit()
    return Response(status_code=204)


@router.post("/me/invites/{invite_id}/decline", status_code=204)
def decline_my_invite(invite_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    db.delete(_mine(db, user, invite_id))
    db.commit()
    return Response(status_code=204)
