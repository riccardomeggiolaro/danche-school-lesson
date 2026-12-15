from datetime import date, timedelta

import pytest

from .test_flow import setup_school


@pytest.fixture()
def outbox(monkeypatch):
    sent = []
    import app.routers.student_invites as si
    monkeypatch.setattr(si, "send_mail", lambda to, subject, text: sent.append((to, subject, text)))
    return sent


def test_teacher_registers_student(client, login, register, outbox):
    school, root, teacher, course = setup_school(client, login, register)
    sid = school["id"]
    other = client.post(f"/api/schools/{sid}/courses", json={"name": "Jazz"}, headers=teacher).json()
    since = (date.today() - timedelta(days=10)).isoformat()
    until = (date.today() + timedelta(days=90)).isoformat()
    body = {"name": "Nuova Studentessa", "email": "Nuova@Example.com",
            "course_ids": [course["id"], other["id"]], "visible_from": since, "active_until": until}

    student0 = register("s0@example.com")
    assert client.post(f"/api/schools/{sid}/students", json=body, headers=student0).status_code == 403

    r = client.post(f"/api/schools/{sid}/students", json=body,
                    headers={**teacher, "Host": "scuola.example"})
    assert r.status_code == 201, r.text
    out = r.json()
    assert out["status"] == "invited" and out["email_sent"] is True
    code = out["invite"]["code"]
    assert out["invite"]["link"] == f"http://scuola.example/?invito={code}"
    to, subject, text = outbox[-1]
    assert to == "nuova@example.com" and code in text and out["invite"]["link"] in text
    assert "Hip hop" in text and "Jazz" in text

    invites = client.get(f"/api/schools/{sid}/student-invites", headers=teacher).json()
    assert [i["email"] for i in invites] == ["nuova@example.com"]

    look = client.get("/api/student-invites/lookup", params={"code": code.lower()}).json()
    assert look == {"role": "student", "name": "Nuova Studentessa", "email": "nuova@example.com",
                    "school_name": "Scuola Danza", "course_names": ["Hip hop", "Jazz"],
                    "existing_account": False}

    # Con un'altra email non vale.
    r = client.post("/api/auth/register", json={
        "email": "altra@example.com", "password": "password123", "name": "x", "course_code": code})
    assert r.status_code == 400
    r = client.post("/api/auth/register", json={
        "email": "nuova@example.com", "password": "password123", "name": "Nuova", "course_code": code})
    assert r.status_code == 201, r.text
    student = {"Authorization": "Bearer " + r.json()["access_token"]}

    me = client.get("/api/me", headers=student).json()
    assert me["memberships"][0]["role"] == "student" and me["memberships"][0]["active_until"] == until
    assert sorted(c["name"] for c in client.get("/api/me/courses", headers=student).json()) == ["Hip hop", "Jazz"]
    students = client.get(f"/api/courses/{course['id']}/students", headers=teacher).json()
    assert students[0]["visible_from"] == since
    # L'invito è stato usato.
    assert client.get(f"/api/schools/{sid}/student-invites", headers=teacher).json() == []
    assert client.get("/api/student-invites/lookup", params={"code": code}).status_code == 404


def test_existing_user_accepts_in_app(client, login, register, outbox):
    school, root, teacher, course = setup_school(client, login, register)
    sid = school["id"]
    existing = register("gia@example.com")
    r = client.post(f"/api/schools/{sid}/students", json={
        "name": "Gia", "email": "gia@example.com", "course_ids": [course["id"]]}, headers=root)
    out = r.json()
    assert out["status"] == "invited" and out["invite"]["existing_account"]
    # Ha già un account: l'email parla dell'invito, non della registrazione.
    to, subject, text = outbox[-1]
    assert subject == "Scuola Danza ti ha invitato"
    assert "Accetta" in text and "accedi" in text
    assert "registr" not in text.lower() and "password" not in text.lower()
    # Non è ancora nella scuola: deve accettare.
    assert client.get("/api/me/courses", headers=existing).json() == []
    look = client.get("/api/student-invites/lookup", params={"code": out["invite"]["code"]}).json()
    assert look["existing_account"] is True
    mine = client.get("/api/me/student-invites", headers=existing).json()
    assert [(i["school_name"], i["course_names"]) for i in mine] == [("Scuola Danza", ["Hip hop"])]
    other = register("altro@example.com")
    assert client.post(f"/api/me/student-invites/{mine[0]['id']}/accept", headers=other).status_code == 404
    assert client.post(f"/api/me/student-invites/{mine[0]['id']}/accept", headers=existing).status_code == 204
    assert [c["name"] for c in client.get("/api/me/courses", headers=existing).json()] == ["Hip hop"]
    assert client.get("/api/me/student-invites", headers=existing).json() == []

    # Già studente della scuola: aggiunto subito ai nuovi corsi.
    jazz = client.post(f"/api/schools/{sid}/courses", json={"name": "Jazz"}, headers=teacher).json()
    r = client.post(f"/api/schools/{sid}/students", json={
        "name": "Gia", "email": "gia@example.com", "course_ids": [jazz["id"]]}, headers=teacher)
    assert r.json()["status"] == "enrolled"
    assert len(client.get("/api/me/courses", headers=existing).json()) == 2

    # Rifiutare un invito lo cancella.
    r = client.post(f"/api/schools/{sid}/students", json={
        "name": "Altro", "email": "altro@example.com", "course_ids": [jazz["id"]]}, headers=teacher)
    inv_id = client.get("/api/me/student-invites", headers=other).json()[0]["id"]
    assert client.post(f"/api/me/student-invites/{inv_id}/decline", headers=other).status_code == 204
    assert client.get(f"/api/schools/{sid}/student-invites", headers=teacher).json() == []
    # Un insegnante della scuola non diventa studente.
    r = client.post(f"/api/schools/{sid}/students", json={
        "name": "T", "email": "teacher@example.com", "course_ids": [course["id"]]}, headers=root)
    assert r.status_code == 400


def test_without_email_resend_and_cancel(client, login, register):
    school, root, teacher, course = setup_school(client, login, register)
    r = client.post(f"/api/schools/{school['id']}/students", json={
        "name": "Ugo", "email": "ugo@example.com", "course_ids": [course["id"]]}, headers=teacher)
    out = r.json()
    # Nessun SMTP nei test: l'invito c'è, l'email no, e si dice perché.
    assert out["status"] == "invited" and out["email_sent"] is False and out["email_error"]
    inv = out["invite"]
    r = client.post(f"/api/student-invites/{inv['id']}/resend", headers=teacher)
    assert r.status_code == 200 and r.json()["invite"]["code"] == inv["code"]
    # Uno studente già registrato può usare il codice dal menu Iscriviti.
    ugo = register("ugo@example.com")
    r = client.post("/api/courses/join", json={"code": inv["code"]}, headers=ugo)
    assert r.status_code == 201
    assert len(client.get("/api/me/courses", headers=ugo).json()) == 1

    r = client.post(f"/api/schools/{school['id']}/students", json={
        "name": "Eva", "email": "eva@example.com", "course_ids": [course["id"]]}, headers=teacher)
    assert client.delete(f"/api/student-invites/{r.json()['invite']['id']}", headers=teacher).status_code == 204
    assert client.get(f"/api/schools/{school['id']}/student-invites", headers=teacher).json() == []


def test_student_in_more_schools(client, login, register, outbox):
    school, root, teacher, course = setup_school(client, login, register)
    other = client.post("/api/schools", json={"name": "Altra"}, headers=root).json()
    inv = client.post(f"/api/schools/{other['id']}/invites", json={"role": "teacher", "name": "X", "email": "other@example.com"}, headers=root).json()["invite"]
    other_teacher = register("other@example.com", invite_code=inv["code"])
    tango = client.post(f"/api/schools/{other['id']}/courses", json={"name": "Tango"},
                        headers=other_teacher).json()

    student = register("s@example.com", course_code=course["enroll_code"])
    assert client.post("/api/courses/join", json={"code": tango["enroll_code"]},
                       headers=student).status_code < 300
    me = client.get("/api/me", headers=student).json()
    assert sorted(m["school_name"] for m in me["memberships"]) == ["Altra", "Scuola Danza"]

    # Documenti e abbonamento separati per scuola.
    uid = me["id"]
    until = (date.today() + timedelta(days=30)).isoformat()
    client.put(f"/api/schools/{school['id']}/students/{uid}/subscription",
               json={"active_until": until}, headers=teacher)
    docs = {d["school_name"]: d for d in client.get("/api/me/documents", headers=student).json()}
    assert docs["Scuola Danza"]["active_until"] == until and docs["Altra"]["active_until"] is None
    t1 = docs["Scuola Danza"]["slots"][0]["type"]["id"]
    t2 = docs["Altra"]["slots"][0]["type"]["id"]
    r = client.put(f"/api/document-types/{t1}/mine", params={"filename": "c.pdf"},
                   content=b"%PDF-1.4 x", headers=student)
    d1 = r.json()["document"]["id"]
    client.post(f"/api/documents/{d1}/approve", json={"expires_on": until}, headers=teacher)
    # La convalida di una scuola non vale per l'altra.
    docs = {d["school_name"]: d for d in client.get("/api/me/documents", headers=student).json()}
    assert docs["Scuola Danza"]["slots"][0]["state"] == "expiring"
    assert docs["Altra"]["slots"][0]["state"] == "missing"
    # L'insegnante dell'altra scuola non convalida i documenti della prima.
    assert client.post(f"/api/documents/{d1}/approve", json={"expires_on": until},
                       headers=other_teacher).status_code == 403
    # "Usa lo stesso file": copia per l'altra scuola, in attesa di convalida.
    r = client.post(f"/api/document-types/{t2}/mine/from/{d1}", headers=student)
    assert r.status_code == 200 and r.json()["state"] == "pending"
    d2 = r.json()["document"]["id"]
    assert d2 != d1
    link = client.get(f"/api/documents/{d2}/link", headers=other_teacher).json()
    assert client.get(link["url"]).content == b"%PDF-1.4 x"
    assert client.post(f"/api/document-types/{t2}/mine/from/{d2}", headers=student).status_code == 400
    assert client.post(f"/api/document-types/{t2}/mine/from/{d1}", headers=other_teacher).status_code in (403, 404)


def test_account_lookup_fills_name(client, login, register, outbox):
    school, root, teacher, course = setup_school(client, login, register)
    sid = school["id"]
    register("mario@example.com")  # nome "mario"
    url = f"/api/schools/{sid}/account-lookup"
    assert client.get(url, params={"email": "nessuno@example.com"}, headers=teacher).json() == {
        "exists": False, "name": "", "role_here": None}
    r = client.get(url, params={"email": " Mario@Example.com "}, headers=teacher).json()
    assert r == {"exists": True, "name": "mario", "role_here": None}
    assert client.get(url, params={"email": "teacher@example.com"}, headers=teacher).json()["role_here"] == "teacher"
    student = register("x@example.com", course_code=course["enroll_code"])
    assert client.get(url, params={"email": "mario@example.com"}, headers=student).status_code == 403
    # L'invito usa il nome dell'account, non quello scritto.
    r = client.post(f"/api/schools/{sid}/students", json={
        "name": "Altro Nome", "email": "mario@example.com", "course_ids": [course["id"]]}, headers=teacher)
    assert r.json()["invite"]["name"] == "mario"


def test_remove_student_from_school(client, login, register):
    import os
    from app.db import SessionLocal
    from app.media import document_path
    from app.models import StudentDocument

    school, root, teacher, course = setup_school(client, login, register)
    sid = school["id"]
    other = client.post("/api/schools", json={"name": "Altra"}, headers=root).json()
    tango = client.post(f"/api/schools/{other['id']}/courses", json={"name": "Tango"}, headers=root).json()
    student = register("s@example.com", course_code=course["enroll_code"])
    client.post("/api/courses/join", json={"code": tango["enroll_code"]}, headers=student)
    uid = client.get("/api/me", headers=student).json()["id"]
    docs = {d["school_name"]: d for d in client.get("/api/me/documents", headers=student).json()}
    paths = {}
    for name, d in docs.items():
        r = client.put(f"/api/document-types/{d['slots'][0]['type']['id']}/mine",
                       params={"filename": "c.pdf"}, content=b"%PDF-1.4 x", headers=student)
        with SessionLocal() as db:
            paths[name] = document_path(db.get(StudentDocument, r.json()["document"]["id"]).file)

    # Un insegnante non toglie altri insegnanti né studenti di altre scuole.
    tid = client.get("/api/me", headers=teacher).json()["id"]
    assert client.delete(f"/api/schools/{sid}/members/{tid}", headers=teacher).status_code == 403
    assert client.delete(f"/api/schools/{other['id']}/members/{uid}", headers=teacher).status_code == 403

    assert client.delete(f"/api/schools/{sid}/members/{uid}", headers=teacher).status_code == 204
    me = client.get("/api/me", headers=student).json()
    assert [m["school_name"] for m in me["memberships"]] == ["Altra"]
    assert [c["name"] for c in client.get("/api/me/courses", headers=student).json()] == ["Tango"]
    assert [d["school_name"] for d in client.get("/api/me/documents", headers=student).json()] == ["Altra"]
    assert not os.path.exists(paths["Scuola Danza"]) and os.path.exists(paths["Altra"])
    assert client.get(f"/api/schools/{sid}/students", headers=teacher).json() == []
