import os
from pathlib import Path

from fastapi import APIRouter, Depends, HTTPException, Query, Request, Response, status
from fastapi.responses import FileResponse
from sqlalchemy import select
from sqlalchemy.orm import Session

from ..config import get_settings
from ..db import get_db
from ..deps import (
    course_access,
    current_user,
    get_course,
    require_course_staff,
    student_active_until,
    student_visible_from,
)
from ..media import VIDEO_TYPES, delete_videos, new_video_name, video_path
from ..models import STAFF_ROLES, Lesson, Role, User
from ..schemas import LessonIn, LessonOut, LessonPatch, PlaybackOut
from ..security import check_stream_token, create_stream_token
from ..video_links import classify

router = APIRouter(tags=["lezioni"])


def check_video_url(url: str | None) -> str:
    url = (url or "").strip()
    if not url.lower().startswith("https://") or len(url) < 12:
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_ENTITY, "Il link del video deve iniziare con https://"
        )
    return url


def has_video(lesson: Lesson) -> bool:
    return bool(lesson.video_file) if lesson.source == "upload" else bool(lesson.video_url)


def kind_of(lesson: Lesson) -> str | None:
    if not has_video(lesson):
        return None
    return "upload" if lesson.source == "upload" else classify(lesson.video_url).kind


def _out(lesson: Lesson, role: Role, active_until=None) -> LessonOut:
    staff = role in STAFF_ROLES
    return LessonOut(
        id=lesson.id,
        course_id=lesson.course_id,
        title=lesson.title,
        description=lesson.description,
        lesson_date=lesson.lesson_date,
        created_at=lesson.created_at,
        source=lesson.source,
        video_kind=kind_of(lesson),
        video_url=lesson.video_url if staff and lesson.source == "link" else None,
        video_size=lesson.video_size if staff else None,
        locked=is_locked(lesson, role, active_until),
    )


def visible_to_student(lesson: Lesson, visible_from) -> bool:
    """Lo studente vede le lezioni con video dal giorno dell'iscrizione in poi."""
    return has_video(lesson) and (visible_from is None or lesson.lesson_date >= visible_from)


def is_locked(lesson: Lesson, role: Role, active_until) -> bool:
    """Lo studente vede solo le lezioni con data entro la fine dell'abbonamento."""
    return role == Role.student and active_until is not None and lesson.lesson_date > active_until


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
    if role in STAFF_ROLES:
        return [_out(x, role) for x in lessons]
    until = student_active_until(db, user, course.school_id)
    since = student_visible_from(db, user, course.id)
    # Gli studenti non vedono le lezioni senza video né quelle prima dell'iscrizione.
    return [_out(x, role, until) for x in lessons if visible_to_student(x, since)]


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
        source=data.source,
        video_url=check_video_url(data.video_url) if data.source == "link" else None,
        created_by_id=user.id,
    )
    db.add(lesson)
    db.commit()
    return _out(lesson, role)


@router.get("/lessons/{lesson_id}", response_model=LessonOut)
def read_lesson(lesson_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    lesson = _lesson(db, lesson_id)
    role = course_access(db, user, lesson.course)
    if role not in STAFF_ROLES and not visible_to_student(
        lesson, student_visible_from(db, user, lesson.course_id)
    ):
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Lezione non trovata")
    until = student_active_until(db, user, lesson.course.school_id) if role == Role.student else None
    return _out(lesson, role, until)


@router.patch("/lessons/{lesson_id}", response_model=LessonOut)
def update_lesson(
    lesson_id: int, data: LessonPatch,
    user: User = Depends(current_user), db: Session = Depends(get_db),
):
    lesson = _lesson(db, lesson_id)
    role = require_course_staff(db, user, lesson.course)
    old_file = None
    if data.title is not None:
        lesson.title = data.title.strip()
    if data.description is not None:
        lesson.description = data.description.strip()
    if data.lesson_date is not None:
        lesson.lesson_date = data.lesson_date
    source = data.source or lesson.source
    if source == "link":
        if data.video_url is not None or lesson.source != "link":
            lesson.video_url = check_video_url(data.video_url)
        if lesson.video_file:
            old_file = lesson.video_file
            lesson.video_file = None
            lesson.video_size = None
    else:
        lesson.video_url = None
    lesson.source = source
    db.commit()
    delete_videos([old_file])
    return _out(lesson, role)


@router.delete("/lessons/{lesson_id}", status_code=204)
def delete_lesson(lesson_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    lesson = _lesson(db, lesson_id)
    require_course_staff(db, user, lesson.course)
    old_file = lesson.video_file
    db.delete(lesson)
    db.commit()
    delete_videos([old_file])
    return Response(status_code=204)


@router.put("/lessons/{lesson_id}/video", response_model=LessonOut)
async def upload_video(
    lesson_id: int,
    request: Request,
    filename: str = Query(min_length=1, max_length=255),
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
):
    """Carica (o sostituisce) il file video: il corpo della richiesta è il file stesso."""
    lesson = _lesson(db, lesson_id)
    role = require_course_staff(db, user, lesson.course)
    ext = Path(filename).suffix.lower()
    if ext not in VIDEO_TYPES:
        raise HTTPException(
            status.HTTP_415_UNSUPPORTED_MEDIA_TYPE,
            "Formato non supportato: carica un video .mp4, .mov, .m4v o .webm",
        )
    limit = get_settings().max_upload_mb * 1024 * 1024
    declared = request.headers.get("content-length")
    if declared and declared.isdigit() and int(declared) > limit:
        raise HTTPException(
            status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
            f"Il video supera il limite di {get_settings().max_upload_mb} MB",
        )

    name = new_video_name(ext)
    path = video_path(name)
    size = 0
    try:
        with open(path, "wb") as f:
            async for chunk in request.stream():
                size += len(chunk)
                if size > limit:
                    raise HTTPException(
                        status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
                        f"Il video supera il limite di {get_settings().max_upload_mb} MB",
                    )
                f.write(chunk)
    except BaseException:
        os.remove(path)
        raise
    if size == 0:
        os.remove(path)
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "Il file è vuoto")

    old_file = lesson.video_file
    lesson.source = "upload"
    lesson.video_url = None
    lesson.video_file = name
    lesson.video_size = size
    db.commit()
    delete_videos([old_file])
    return _out(lesson, role)


@router.get("/lessons/{lesson_id}/play", response_model=PlaybackOut)
def play(lesson_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    """Dice al player cosa aprire, solo a chi può vedere il corso."""
    lesson = _lesson(db, lesson_id)
    role = course_access(db, user, lesson.course)
    if role == Role.student and not visible_to_student(
        lesson, student_visible_from(db, user, lesson.course_id)
    ):
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Lezione non trovata")
    until = student_active_until(db, user, lesson.course.school_id) if role == Role.student else None
    if is_locked(lesson, role, until):
        raise HTTPException(
            status.HTTP_403_FORBIDDEN,
            f"Abbonamento scaduto il {until.strftime('%d/%m/%Y')}: rivolgiti alla scuola",
        )
    if not has_video(lesson):
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Il video non è ancora stato caricato")
    if lesson.source == "upload":
        token = create_stream_token(user.id, lesson.id)
        return PlaybackOut(url=f"/api/lessons/{lesson.id}/stream?t={token}", kind="mp4")
    link = classify(lesson.video_url)
    return PlaybackOut(
        url=link.url, kind=link.kind, video_id=link.video_id, original_url=lesson.video_url
    )


@router.get("/lessons/{lesson_id}/stream")
def stream(lesson_id: int, t: str = Query(), db: Session = Depends(get_db)):
    """Streaming del file caricato (con supporto Range per avanzare nel video)."""
    if not check_stream_token(t, lesson_id):
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Link di riproduzione scaduto")
    lesson = _lesson(db, lesson_id)
    if lesson.source != "upload" or not lesson.video_file:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Video non trovato")
    path = video_path(lesson.video_file)
    if not path.exists():
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Video non trovato")
    return FileResponse(
        path,
        media_type=VIDEO_TYPES.get(path.suffix, "video/mp4"),
        content_disposition_type="inline",
        headers={"Cache-Control": "private, max-age=3600"},
    )
