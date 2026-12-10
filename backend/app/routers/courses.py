from fastapi import APIRouter, Depends, HTTPException, Response, status
from sqlalchemy import func, or_, select
from sqlalchemy.orm import Session

from ..db import get_db
from ..deps import (
    course_access,
    current_user,
    get_course,
    require_course_staff,
    require_school_role,
    role_in_school,
    student_visible_from,
)
from ..media import delete_videos
from ..models import STAFF_ROLES, Course, Enrollment, Lesson, Membership, Role, School, User
from ..schemas import (
    CourseIn,
    CourseOut,
    CoursePatch,
    SchoolStudentOut,
    StudentOut,
    VisibleFromIn,
)
from ..security import random_code
from .documents import school_types, summarize, user_docs

router = APIRouter(tags=["corsi"])


def _new_enroll_code(db: Session) -> str:
    while True:
        code = random_code(8)
        if not db.scalar(select(Course.id).where(Course.enroll_code == code)):
            return code


def _out(db: Session, course: Course, role: Role, user: User | None = None) -> CourseOut:
    q = select(func.count(Lesson.id)).where(Lesson.course_id == course.id)
    if role not in STAFF_ROLES:
        q = q.where(or_(Lesson.video_file.is_not(None), Lesson.video_url.is_not(None)))
        since = student_visible_from(db, user, course.id) if user else None
        if since is not None:
            q = q.where(Lesson.lesson_date >= since)
    count = db.scalar(q) or 0
    return CourseOut(
        id=course.id,
        school_id=course.school_id,
        school_name=course.school.name,
        name=course.name,
        description=course.description,
        my_role=role,
        lesson_count=count,
        enroll_code=course.enroll_code if role in STAFF_ROLES else None,
    )


@router.get("/me/courses", response_model=list[CourseOut])
def my_courses(user: User = Depends(current_user), db: Session = Depends(get_db)):
    """Tutti i corsi visibili all'utente, in tutte le sue scuole."""
    out: list[CourseOut] = []
    if user.is_superadmin:
        for course in db.scalars(select(Course)):
            out.append(_out(db, course, Role.admin))
        out.sort(key=lambda c: (c.school_name.lower(), c.name.lower()))
        return out
    memberships = db.scalars(select(Membership).where(Membership.user_id == user.id)).all()
    for m in memberships:
        q = select(Course).where(Course.school_id == m.school_id)
        if m.role == Role.student:
            q = q.join(Enrollment).where(Enrollment.user_id == user.id)
        for course in db.scalars(q.order_by(Course.name)):
            out.append(_out(db, course, m.role, user))
    out.sort(key=lambda c: (c.school_name.lower(), c.name.lower()))
    return out


@router.get("/schools/{school_id}/courses", response_model=list[CourseOut])
def school_courses(school_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    if db.get(School, school_id) is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Scuola non trovata")
    role = require_school_role(db, user, school_id)
    q = select(Course).where(Course.school_id == school_id)
    if role == Role.student:
        q = q.join(Enrollment).where(Enrollment.user_id == user.id)
    return [_out(db, c, role, user) for c in db.scalars(q.order_by(Course.name))]


@router.post("/schools/{school_id}/courses", response_model=CourseOut, status_code=201)
def create_course(
    school_id: int, data: CourseIn,
    user: User = Depends(current_user), db: Session = Depends(get_db),
):
    if db.get(School, school_id) is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Scuola non trovata")
    role = require_school_role(db, user, school_id, *STAFF_ROLES)
    course = Course(
        school_id=school_id,
        name=data.name.strip(),
        description=data.description.strip(),
        enroll_code=_new_enroll_code(db),
    )
    db.add(course)
    db.commit()
    return _out(db, course, role)


@router.get("/courses/{course_id}", response_model=CourseOut)
def read_course(course_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    course = get_course(db, course_id)
    return _out(db, course, course_access(db, user, course), user)


@router.patch("/courses/{course_id}", response_model=CourseOut)
def update_course(
    course_id: int, data: CoursePatch,
    user: User = Depends(current_user), db: Session = Depends(get_db),
):
    course = get_course(db, course_id)
    role = require_course_staff(db, user, course)
    if data.name is not None:
        course.name = data.name.strip()
    if data.description is not None:
        course.description = data.description.strip()
    db.commit()
    return _out(db, course, role)


@router.delete("/courses/{course_id}", status_code=204)
def delete_course(course_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    course = get_course(db, course_id)
    require_course_staff(db, user, course)
    files = db.scalars(select(Lesson.video_file).where(Lesson.course_id == course.id)).all()
    db.delete(course)
    db.commit()
    delete_videos(files)
    return Response(status_code=204)


@router.post("/courses/{course_id}/regenerate-code", response_model=CourseOut)
def regenerate_code(course_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    """Nuovo codice di iscrizione: il vecchio smette di funzionare (gli iscritti restano)."""
    course = get_course(db, course_id)
    role = require_course_staff(db, user, course)
    course.enroll_code = _new_enroll_code(db)
    db.commit()
    return _out(db, course, role)


@router.get("/courses/{course_id}/students", response_model=list[StudentOut])
def list_students(course_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    course = get_course(db, course_id)
    require_course_staff(db, user, course)
    rows = db.execute(
        select(User.id, User.name, User.email, Enrollment.created_at, Enrollment.visible_from)
        .join(Enrollment, Enrollment.user_id == User.id)
        .where(Enrollment.course_id == course_id)
        .order_by(User.name)
    ).all()
    return [
        StudentOut(user_id=r[0], name=r[1], email=r[2], enrolled_at=r[3], visible_from=r[4])
        for r in rows
    ]


@router.get("/schools/{school_id}/students", response_model=list[SchoolStudentOut])
def school_students(school_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    """Tutti gli studenti della scuola con i corsi a cui sono iscritti."""
    if db.get(School, school_id) is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Scuola non trovata")
    require_school_role(db, user, school_id, *STAFF_ROLES)
    students = db.execute(
        select(User.id, User.name, User.email, Membership.active_until)
        .join(Membership, Membership.user_id == User.id)
        .where(Membership.school_id == school_id, Membership.role == Role.student)
        .order_by(func.lower(User.name))
    ).all()
    enrolled: dict[int, dict[int, object]] = {}
    for uid, cid, since in db.execute(
        select(Enrollment.user_id, Enrollment.course_id, Enrollment.visible_from)
        .join(Course, Course.id == Enrollment.course_id)
        .where(Course.school_id == school_id)
    ):
        enrolled.setdefault(uid, {})[cid] = since
    types = school_types(db, school_id)
    out = []
    for r in students:
        todo, pending, expiring = summarize(types, user_docs(db, r[0], [t.id for t in types]))
        out.append(SchoolStudentOut(
            user_id=r[0], name=r[1], email=r[2], course_ids=sorted(enrolled.get(r[0], {})),
            visible_from=enrolled.get(r[0], {}),
            active_until=r[3], docs_todo=todo, docs_pending=pending, docs_expiring=expiring,
        ))
    return out


@router.put("/courses/{course_id}/students/{user_id}", status_code=204)
def add_student(
    course_id: int, user_id: int,
    user: User = Depends(current_user), db: Session = Depends(get_db),
):
    """Iscrive al corso uno studente che è già nella scuola."""
    course = get_course(db, course_id)
    require_course_staff(db, user, course)
    role = db.scalar(
        select(Membership.role).where(
            Membership.user_id == user_id, Membership.school_id == course.school_id
        )
    )
    if role != Role.student:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Studente non presente nella scuola")
    exists = db.scalar(
        select(Enrollment.id).where(Enrollment.course_id == course_id, Enrollment.user_id == user_id)
    )
    if exists is None:
        db.add(Enrollment(user_id=user_id, course_id=course_id))
        db.commit()
    return Response(status_code=204)


@router.put("/courses/{course_id}/students/{user_id}/visible-from", status_code=204)
def set_visible_from(
    course_id: int, user_id: int, data: VisibleFromIn,
    user: User = Depends(current_user), db: Session = Depends(get_db),
):
    """Da che giorno lo studente vede le lezioni del corso."""
    course = get_course(db, course_id)
    require_course_staff(db, user, course)
    enrollment = db.scalar(
        select(Enrollment).where(Enrollment.course_id == course_id, Enrollment.user_id == user_id)
    )
    if enrollment is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Studente non iscritto")
    enrollment.visible_from = data.visible_from
    db.commit()
    return Response(status_code=204)


@router.delete("/courses/{course_id}/students/{user_id}", status_code=204)
def remove_student(
    course_id: int, user_id: int,
    user: User = Depends(current_user), db: Session = Depends(get_db),
):
    course = get_course(db, course_id)
    if user_id != user.id:
        require_course_staff(db, user, course)
    enrollment = db.scalar(
        select(Enrollment).where(Enrollment.course_id == course_id, Enrollment.user_id == user_id)
    )
    if enrollment is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Studente non iscritto")
    db.delete(enrollment)
    db.commit()
    return Response(status_code=204)


@router.delete("/courses/{course_id}/enrollment", status_code=204)
def leave_course(course_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    return remove_student(course_id, user.id, user, db)
