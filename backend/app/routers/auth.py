from datetime import datetime, timezone

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy import func, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from ..db import get_db
from ..deps import current_user
from ..models import Invite, Membership, Role, School, User
from ..schemas import CodeIn, JoinedOut, LoginIn, MembershipOut, MeOut, RegisterIn, TokenOut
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


def _find_school(db: Session, code: str) -> School:
    school = db.scalar(select(School).where(School.enroll_code == normalize_code(code)))
    if school is None:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "Codice della scuola non valido")
    return school


def apply_invite(db: Session, user: User, invite: Invite) -> None:
    membership = db.scalar(
        select(Membership).where(
            Membership.user_id == user.id, Membership.school_id == invite.school_id
        )
    )
    if membership is None:
        db.add(Membership(user_id=user.id, school_id=invite.school_id, role=invite.role))
    elif membership.role != Role.admin:
        # Un invito promuove (studente -> insegnante -> admin), mai declassa.
        membership.role = invite.role
    invite.used_by_id = user.id
    invite.used_at = datetime.now(timezone.utc)


def join_school(db: Session, user: User, school: School) -> None:
    """Lo studente entra nella scuola senza corsi: glieli assegna l'insegnante."""
    membership = db.scalar(
        select(Membership).where(
            Membership.user_id == user.id, Membership.school_id == school.id
        )
    )
    if membership is None:
        db.add(Membership(user_id=user.id, school_id=school.id, role=Role.student))
    elif membership.role != Role.student:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "Sei già insegnante di questa scuola")
    else:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, f"Fai già parte di {school.name}")


@router.post("/auth/register", response_model=TokenOut, status_code=201)
def register(data: RegisterIn, db: Session = Depends(get_db)):
    email = data.email.lower()
    if db.scalar(select(User.id).where(func.lower(User.email) == email)):
        raise HTTPException(status.HTTP_409_CONFLICT, "Email già registrata")
    invite = _find_invite(db, data.invite_code) if data.invite_code else None
    school = student_invite = None
    code = data.school_code or data.course_code
    if code:
        # Il campo accetta il codice della scuola o l'invito personale dell'insegnante.
        student_invite = find_student_invite(db, code)
        if student_invite is None:
            school = _find_school(db, code)
        elif student_invite.email.lower() != email:
            raise HTTPException(
                status.HTTP_400_BAD_REQUEST,
                f"Questo invito è per {student_invite.email}: registrati con quell'indirizzo",
            )

    user = User(email=email, name=data.name.strip(), password_hash=hash_password(data.password))
    db.add(user)
    try:
        db.flush()
    except IntegrityError:
        db.rollback()
        raise HTTPException(status.HTTP_409_CONFLICT, "Email già registrata")
    if invite:
        apply_invite(db, user, invite)
        db.flush()
    if school:
        join_school(db, user, school)
    if student_invite:
        use_student_invite(db, user, student_invite)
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


@router.post("/schools/join", response_model=JoinedOut, status_code=201)
@router.post("/courses/join", response_model=JoinedOut, status_code=201, include_in_schema=False)
def join(data: CodeIn, user: User = Depends(current_user), db: Session = Depends(get_db)):
    """Entra in una scuola con il suo codice (o con l'invito personale)."""
    _not_owner(user)
    student_invite = find_student_invite(db, data.code)
    if student_invite is not None:
        school = student_invite.school
        use_student_invite(db, user, student_invite)
    else:
        school = _find_school(db, data.code)
        join_school(db, user, school)
    db.commit()
    return JoinedOut(school_id=school.id, school_name=school.name)
