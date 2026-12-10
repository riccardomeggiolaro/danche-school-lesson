from fastapi import APIRouter, Depends, HTTPException, Response, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from ..config import get_settings
from ..db import get_db
from ..deps import course_access, current_user, get_course, require_course_staff
from ..models import STAFF_ROLES, Lesson, Role, User
from ..schemas import LessonIn, LessonOut, LessonPatch, PlaybackOut, video_kind

router = APIRouter(tags=["lezioni"])


def check_video_url(url: str) -> str:
    url = url.strip()
    allowed = ("https://", "http://") if get_settings().allow_http_video else ("https://",)
    if not url.lower().startswith(allowed):
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_ENTITY, "Il link del video deve iniziare con https://"
        )
    if video_kind(url) is None:
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_ENTITY,
            "Il link deve puntare direttamente a un file .mp4 o a una playlist .m3u8",
        )
    return url


def _out(lesson: Lesson, role: Role) -> LessonOut:
    return LessonOut(
        id=lesson.id,
        course_id=lesson.course_id,
        title=lesson.title,
        description=lesson.description,
        lesson_date=lesson.lesson_date,
        created_at=lesson.created_at,
        video_url=lesson.video_url if role in STAFF_ROLES else None,
    )


def _lesson(db: Session, lesson_id: int) -> Lesson:
    lesson = db.get(Lesson, lesson_id)
    if lesson is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Lezione non trovata")
    return lesson


@router.get("/courses/{course_id}/lessons", response_model=list[LessonOut])
def list_lessons(course_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    course = get_course(db, course_id)
    role = course_access(db, user, course)
    lessons = db.scalars(
        select(Lesson)
        .where(Lesson.course_id == course_id)
        .order_by(Lesson.lesson_date.desc(), Lesson.id.desc())
    )
    return [_out(lesson, role) for lesson in lessons]


@router.post("/courses/{course_id}/lessons", response_model=LessonOut, status_code=201)
def create_lesson(
    course_id: int, data: LessonIn,
    user: User = Depends(current_user), db: Session = Depends(get_db),
):
    course = get_course(db, course_id)
    role = require_course_staff(db, user, course)
    lesson = Lesson(
        course_id=course.id,
        title=data.title.strip(),
        description=data.description.strip(),
        lesson_date=data.lesson_date,
        video_url=check_video_url(data.video_url),
        created_by_id=user.id,
    )
    db.add(lesson)
    db.commit()
    return _out(lesson, role)


@router.get("/lessons/{lesson_id}", response_model=LessonOut)
def read_lesson(lesson_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    lesson = _lesson(db, lesson_id)
    return _out(lesson, course_access(db, user, lesson.course))


@router.patch("/lessons/{lesson_id}", response_model=LessonOut)
def update_lesson(
    lesson_id: int, data: LessonPatch,
    user: User = Depends(current_user), db: Session = Depends(get_db),
):
    lesson = _lesson(db, lesson_id)
    role = require_course_staff(db, user, lesson.course)
    if data.title is not None:
        lesson.title = data.title.strip()
    if data.description is not None:
        lesson.description = data.description.strip()
    if data.lesson_date is not None:
        lesson.lesson_date = data.lesson_date
    if data.video_url is not None:
        lesson.video_url = check_video_url(data.video_url)
    db.commit()
    return _out(lesson, role)


@router.delete("/lessons/{lesson_id}", status_code=204)
def delete_lesson(lesson_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    lesson = _lesson(db, lesson_id)
    require_course_staff(db, user, lesson.course)
    db.delete(lesson)
    db.commit()
    return Response(status_code=204)


@router.get("/lessons/{lesson_id}/play", response_model=PlaybackOut)
def play(lesson_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    """Restituisce il link al player dell'app solo a chi può vedere il corso."""
    lesson = _lesson(db, lesson_id)
    course_access(db, user, lesson.course)
    return PlaybackOut(url=lesson.video_url, kind=video_kind(lesson.video_url) or "mp4")
