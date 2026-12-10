import os
from datetime import date, timedelta

from app.media import document_path

from .test_flow import setup_school

PDF = b"%PDF-1.4 certificato di prova"


def _student(client, register, course):
    student = register("doc@example.com", course_code=course["enroll_code"])
    uid = client.get("/api/me", headers=student).json()["id"]
    return student, uid


def test_document_lifecycle(client, login, register):
    school, root, teacher, course = setup_school(client, login, register)
    sid = school["id"]
    student, uid = _student(client, register, course)

    # Ogni nuova scuola chiede il certificato medico.
    mine = client.get("/api/me/documents", headers=student).json()
    assert len(mine) == 1 and mine[0]["active_until"] is None
    slot = mine[0]["slots"][0]
    assert slot["type"]["name"] == "Certificato medico" and slot["state"] == "missing"
    tid = slot["type"]["id"]
    rows = client.get(f"/api/schools/{sid}/students", headers=teacher).json()
    assert rows[0]["docs_todo"] == 1

    # Formato non valido, poi caricamento: in attesa di convalida.
    r = client.put(f"/api/document-types/{tid}/mine", params={"filename": "a.exe"},
                   content=b"x", headers=student)
    assert r.status_code == 415
    r = client.put(f"/api/document-types/{tid}/mine", params={"filename": "cert.pdf"},
                   content=PDF, headers=student)
    assert r.status_code == 200 and r.json()["state"] == "pending"
    doc_id = r.json()["document"]["id"]
    rows = client.get(f"/api/schools/{sid}/students", headers=teacher).json()
    assert (rows[0]["docs_todo"], rows[0]["docs_pending"]) == (0, 1)

    # Il file si apre con il link a scadenza (studente e insegnante, non altri).
    link = client.get(f"/api/documents/{doc_id}/link", headers=teacher).json()
    assert link["content_type"] == "application/pdf"
    assert client.get(link["url"]).content == PDF
    assert client.get(f"/api/documents/{doc_id}/file?t=sbagliato").status_code == 403
    other = register("other@example.com")
    assert client.get(f"/api/documents/{doc_id}/link", headers=other).status_code == 403

    # Lo studente non può convalidarsi da solo; serve la scadenza.
    assert client.post(f"/api/documents/{doc_id}/approve", json={}, headers=student).status_code == 403
    assert client.post(f"/api/documents/{doc_id}/approve", json={}, headers=teacher).status_code == 422
    r = client.post(f"/api/documents/{doc_id}/reject", json={"reason": "Illeggibile"}, headers=teacher)
    assert r.json()["state"] == "rejected" and r.json()["document"]["reject_reason"] == "Illeggibile"

    # Ricarica: il vecchio file sparisce, poi convalida.
    from app.db import SessionLocal
    from app.models import StudentDocument
    with SessionLocal() as db:
        old = db.get(StudentDocument, doc_id).file
    client.put(f"/api/document-types/{tid}/mine", params={"filename": "cert.jpg"},
               content=PDF, headers=student)
    assert not os.path.exists(document_path(old))
    future = (date.today() + timedelta(days=200)).isoformat()
    r = client.post(f"/api/documents/{doc_id}/approve", json={"expires_on": future}, headers=root)
    assert r.json()["state"] == "valid"

    soon = (date.today() + timedelta(days=10)).isoformat()
    r = client.post(f"/api/documents/{doc_id}/approve", json={"expires_on": soon}, headers=teacher)
    assert r.json()["state"] == "expiring"
    past = (date.today() - timedelta(days=1)).isoformat()
    r = client.post(f"/api/documents/{doc_id}/approve", json={"expires_on": past}, headers=teacher)
    assert r.json()["state"] == "expired"
    rows = client.get(f"/api/schools/{sid}/students", headers=teacher).json()
    assert rows[0]["docs_todo"] == 1

    # Il gestore configura i documenti; l'insegnante no.
    r = client.post(f"/api/schools/{sid}/document-types",
                    json={"name": "Liberatoria", "required": False, "has_expiry": False}, headers=teacher)
    assert r.status_code == 403
    r = client.post(f"/api/schools/{sid}/document-types",
                    json={"name": "Liberatoria", "required": False, "has_expiry": False}, headers=root)
    assert r.status_code == 201
    slots = client.get(f"/api/schools/{sid}/students/{uid}/documents", headers=teacher).json()["slots"]
    assert [s["state"] for s in slots] == ["expired", "missing"]

    # Eliminare il tipo elimina anche i file.
    with SessionLocal() as db:
        name = db.get(StudentDocument, doc_id).file
    assert client.delete(f"/api/document-types/{tid}", headers=root).status_code == 204
    assert not os.path.exists(document_path(name))


def test_subscription_locks_later_lessons(client, login, register):
    school, root, teacher, course = setup_school(client, login, register)
    sid = school["id"]
    student, uid = _student(client, register, course)
    for d in ("2026-01-10", "2026-03-31", "2026-04-15"):
        client.post(f"/api/courses/{course['id']}/lessons", json={
            "title": d, "lesson_date": d, "video_url": "https://x.com/v.mp4",
        }, headers=teacher)

    r = client.put(f"/api/schools/{sid}/students/{uid}/subscription",
                   json={"active_until": "2026-03-31"}, headers=student)
    assert r.status_code == 403
    r = client.put(f"/api/schools/{sid}/students/{uid}/subscription",
                   json={"active_until": "2026-03-31"}, headers=teacher)
    assert r.status_code == 204

    lessons = client.get(f"/api/courses/{course['id']}/lessons", headers=student).json()
    assert {x["title"]: x["locked"] for x in lessons} == {
        "2026-04-15": True, "2026-03-31": False, "2026-01-10": False,
    }
    locked = next(x for x in lessons if x["locked"])
    r = client.get(f"/api/lessons/{locked['id']}/play", headers=student)
    assert r.status_code == 403 and "31/03/2026" in r.json()["detail"]
    ok = next(x for x in lessons if not x["locked"])
    assert client.get(f"/api/lessons/{ok['id']}/play", headers=student).status_code == 200
    # L'insegnante vede tutto.
    assert not any(x["locked"] for x in client.get(
        f"/api/courses/{course['id']}/lessons", headers=teacher).json())

    me = client.get("/api/me", headers=student).json()
    assert me["memberships"][0]["active_until"] == "2026-03-31"
    rows = client.get(f"/api/schools/{sid}/students", headers=teacher).json()
    assert rows[0]["active_until"] == "2026-03-31"

    # Senza limite tutto torna visibile.
    client.put(f"/api/schools/{sid}/students/{uid}/subscription", json={"active_until": None}, headers=teacher)
    assert client.get(f"/api/lessons/{locked['id']}/play", headers=student).status_code == 200
