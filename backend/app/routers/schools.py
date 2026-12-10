from datetime import datetime, timedelta, timezone

from fastapi import APIRouter, Depends, HTTPException, Response, status
from sqlalchemy import delete, select
from sqlalchemy.orm import Session

from ..config import get_settings
from ..db import get_db
from ..deps import current_user, require_school_role, require_superadmin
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
from ..schemas import (
    InviteIn,
    InviteOut,
    MemberOut,
    RoleIn,
    SchoolCodeOut,
    SchoolIn,
    SchoolOut,
)
from ..security import random_code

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


def new_school_code(db: Session) -> str:
    while True:
        code = random_code(8)
        if not db.scalar(select(School.id).where(School.enroll_code == code)):
            return code


@router.post("/schools", response_model=SchoolOut, status_code=201)
def create_school(
    data: SchoolIn, _: User = Depends(require_superadmin), db: Session = Depends(get_db)
):
    school = School(name=data.name.strip(), enroll_code=new_school_code(db))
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


# --- codice di iscrizione degli studenti ---------------------------------

@router.get("/schools/{school_id}/enroll-code", response_model=SchoolCodeOut)
def school_code(school_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    school = _school(db, school_id)
    require_school_role(db, user, school_id, *STAFF_ROLES)
    if school.enroll_code is None:
        school.enroll_code = new_school_code(db)
        db.commit()
    return SchoolCodeOut(school_id=school.id, school_name=school.name, code=school.enroll_code)


@router.post("/schools/{school_id}/enroll-code", response_model=SchoolCodeOut)
def regenerate_school_code(
    school_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)
):
    """Nuovo codice: il vecchio smette di funzionare, chi è già dentro resta."""
    school = _school(db, school_id)
    require_school_role(db, user, school_id, *STAFF_ROLES)
    school.enroll_code = new_school_code(db)
    db.commit()
    return SchoolCodeOut(school_id=school.id, school_name=school.name, code=school.enroll_code)


# --- inviti -------------------------------------------------------------

@router.get("/schools/{school_id}/invites", response_model=list[InviteOut])
def list_invites(school_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    _school(db, school_id)
    require_school_role(db, user, school_id, Role.admin)
    return db.scalars(
        select(Invite).where(Invite.school_id == school_id).order_by(Invite.created_at.desc())
    ).all()


@router.post("/schools/{school_id}/invites", response_model=InviteOut, status_code=201)
def create_invite(
    school_id: int, data: InviteIn,
    user: User = Depends(current_user), db: Session = Depends(get_db),
):
    _school(db, school_id)
    require_school_role(db, user, school_id, Role.admin)
    while True:
        code = random_code(10)
        if not db.scalar(select(Invite.id).where(Invite.code == code)):
            break
    invite = Invite(
        school_id=school_id,
        role=data.role,
        code=code,
        note=data.note.strip(),
        expires_at=datetime.now(timezone.utc) + timedelta(days=get_settings().invite_valid_days),
    )
    db.add(invite)
    db.commit()
    return invite


@router.delete("/invites/{invite_id}", status_code=204)
def revoke_invite(invite_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    invite = db.get(Invite, invite_id)
    if invite is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Invito non trovato")
    require_school_role(db, user, invite.school_id, Role.admin)
    db.delete(invite)
    db.commit()
    return Response(status_code=204)
