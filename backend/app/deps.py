from fastapi import Depends, HTTPException, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy import select
from sqlalchemy.orm import Session

from .db import get_db
from .models import STAFF_ROLES, Course, Enrollment, Membership, Role, User
from .security import decode_token

bearer = HTTPBearer(auto_error=False)


def current_user(
    creds: HTTPAuthorizationCredentials | None = Depends(bearer),
    db: Session = Depends(get_db),
) -> User:
    user_id = decode_token(creds.credentials) if creds else None
    user = db.get(User, user_id) if user_id else None
    if user is None:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Accesso richiesto")
    return user


def require_superadmin(user: User = Depends(current_user)) -> User:
    if not user.is_superadmin:
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Solo il gestore della piattaforma")
    return user


def role_in_school(db: Session, user: User, school_id: int) -> Role | None:
    if user.is_superadmin:
        return Role.admin
    return db.scalar(
        select(Membership.role).where(
            Membership.user_id == user.id, Membership.school_id == school_id
        )
    )


def require_school_role(db: Session, user: User, school_id: int, *roles: Role) -> Role:
    role = role_in_school(db, user, school_id)
    if role is None or (roles and role not in roles):
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Permessi insufficienti per questa scuola")
    return role


def get_course(db: Session, course_id: int) -> Course:
    course = db.get(Course, course_id)
    if course is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Corso non trovato")
    return course


def is_enrolled(db: Session, user: User, course_id: int) -> bool:
    return (
        db.scalar(
            select(Enrollment.id).where(
                Enrollment.user_id == user.id, Enrollment.course_id == course_id
            )
        )
        is not None
    )


def course_access(db: Session, user: User, course: Course) -> Role:
    """Ritorna il ruolo con cui l'utente vede il corso, o 403.

    Admin e insegnanti della scuola vedono tutti i corsi; gli studenti solo
    quelli a cui sono iscritti.
    """
    role = role_in_school(db, user, course.school_id)
    if role in STAFF_ROLES:
        return role
    if role == Role.student and is_enrolled(db, user, course.id):
        return role
    raise HTTPException(status.HTTP_403_FORBIDDEN, "Non sei iscritto a questo corso")


def require_course_staff(db: Session, user: User, course: Course) -> Role:
    return require_school_role(db, user, course.school_id, *STAFF_ROLES)


def student_active_until(db: Session, user: User, school_id: int):
    """Ultimo giorno di abbonamento dello studente nella scuola (None = senza limite)."""
    return db.scalar(
        select(Membership.active_until).where(
            Membership.user_id == user.id,
            Membership.school_id == school_id,
            Membership.role == Role.student,
        )
    )


def student_visible_from(db: Session, user: User, course_id: int):
    """Da che giorno lo studente vede le lezioni del corso (None se non iscritto)."""
    return db.scalar(
        select(Enrollment.visible_from).where(
            Enrollment.user_id == user.id, Enrollment.course_id == course_id
        )
    )


OTHER_SCHOOL = "Questo studente è già iscritto a un'altra scuola"


def ensure_no_other_student_school(
    db: Session, user: User, school_id: int, detail: str = OTHER_SCHOOL
) -> None:
    """Uno studente appartiene a una sola scuola (come insegnante può stare anche altrove)."""
    other = db.scalar(
        select(Membership.id).where(
            Membership.user_id == user.id,
            Membership.role == Role.student,
            Membership.school_id != school_id,
        )
    )
    if other is not None:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, detail)
