from datetime import date
import os

from app.media import video_path
from tests.test_flow import join_course, setup_school

DATA = bytes(range(256)) * 400  # ~100 KB


def new_upload_lesson(client, headers, course_id):
    r = client.post(f"/api/courses/{course_id}/lessons", json={
        "title": "Caricata", "lesson_date": date.today().isoformat(), "source": "upload",
    }, headers=headers)
    assert r.status_code == 201, r.text
    assert r.json()["video_kind"] is None
    return r.json()


def test_upload_and_stream(client, login, register):
    _, _, teacher, course = setup_school(client, login, register)
    student = join_course(client, register, "s@example.com", course)
    lesson = new_upload_lesson(client, teacher, course["id"])

    # Finché il file non c'è, lo studente non vede la lezione.
    assert client.get(f"/api/courses/{course['id']}/lessons", headers=student).json() == []
    assert client.get(f"/api/me/courses", headers=student).json()[0]["lesson_count"] == 0
    assert client.get(f"/api/lessons/{lesson['id']}/play", headers=student).status_code == 404

    # Solo lo staff carica, e solo formati video.
    url = f"/api/lessons/{lesson['id']}/video"
    assert client.put(url, params={"filename": "a.mp4"}, content=DATA, headers=student).status_code == 403
    assert client.put(url, params={"filename": "a.exe"}, content=DATA, headers=teacher).status_code == 415
    r = client.put(url, params={"filename": "Lezione 1.MP4"}, content=DATA,
                   headers={**teacher, "Content-Type": "video/mp4"})
    assert r.status_code == 200, r.text
    assert r.json()["video_kind"] == "upload" and r.json()["video_size"] == len(DATA)

    lessons = client.get(f"/api/courses/{course['id']}/lessons", headers=student).json()
    assert len(lessons) == 1 and lessons[0]["video_size"] is None

    play = client.get(f"/api/lessons/{lesson['id']}/play", headers=student).json()
    assert play["kind"] == "mp4" and play["url"].startswith(f"/api/lessons/{lesson['id']}/stream?t=")

    # Lo stream non richiede l'header di accesso ma un token valido per quella lezione.
    r = client.get(play["url"])
    assert r.status_code == 200 and r.content == DATA
    assert r.headers["content-type"] == "video/mp4"
    r = client.get(play["url"], headers={"Range": "bytes=100-199"})
    assert r.status_code == 206 and r.content == DATA[100:200]
    assert client.get(f"/api/lessons/{lesson['id']}/stream?t=falso").status_code == 403
    other = new_upload_lesson(client, teacher, course["id"])
    token = play["url"].split("t=")[1]
    assert client.get(f"/api/lessons/{other['id']}/stream?t={token}").status_code == 403

    # Sostituire il file cancella il vecchio; passare a link cancella il file.
    from app.db import SessionLocal
    from app.models import Lesson
    with SessionLocal() as db:
        first = db.get(Lesson, lesson["id"]).video_file
    client.put(url, params={"filename": "b.webm"}, content=b"x" * 10, headers=teacher)
    assert not os.path.exists(video_path(first))
    with SessionLocal() as db:
        second = db.get(Lesson, lesson["id"]).video_file
    assert os.path.exists(video_path(second))
    r = client.patch(f"/api/lessons/{lesson['id']}", json={
        "source": "link", "video_url": "https://youtu.be/dQw4w9WgXcQ",
    }, headers=teacher)
    assert r.status_code == 200 and r.json()["video_kind"] == "youtube"
    assert not os.path.exists(video_path(second))


def test_delete_lesson_removes_file(client, login, register):
    _, _, teacher, course = setup_school(client, login, register)
    lesson = new_upload_lesson(client, teacher, course["id"])
    client.put(f"/api/lessons/{lesson['id']}/video", params={"filename": "a.mp4"},
               content=DATA, headers=teacher)
    from app.db import SessionLocal
    from app.models import Lesson
    with SessionLocal() as db:
        name = db.get(Lesson, lesson["id"]).video_file
    assert os.path.exists(video_path(name))
    assert client.delete(f"/api/lessons/{lesson['id']}", headers=teacher).status_code == 204
    assert not os.path.exists(video_path(name))
    # Eliminando il corso spariscono anche i suoi file.
    lesson = new_upload_lesson(client, teacher, course["id"])
    client.put(f"/api/lessons/{lesson['id']}/video", params={"filename": "b.mp4"},
               content=DATA, headers=teacher)
    with SessionLocal() as db:
        name = db.get(Lesson, lesson["id"]).video_file
    assert client.delete(f"/api/courses/{course['id']}", headers=teacher).status_code == 204
    assert not os.path.exists(video_path(name))


def test_upload_limit(client, login, register, monkeypatch):
    from app.config import get_settings
    _, _, teacher, course = setup_school(client, login, register)
    lesson = new_upload_lesson(client, teacher, course["id"])
    monkeypatch.setattr(get_settings(), "max_upload_mb", 0)
    r = client.put(f"/api/lessons/{lesson['id']}/video", params={"filename": "a.mp4"},
                   content=DATA, headers=teacher)
    assert r.status_code == 413
