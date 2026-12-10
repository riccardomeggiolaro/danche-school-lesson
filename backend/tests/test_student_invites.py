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
    assert look == {"name": "Nuova Studentessa", "email": "nuova@example.com",
                    "school_name": "Scuola Danza", "course_names": ["Hip hop", "Jazz"]}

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


def test_existing_user_enrolled_directly(client, login, register, outbox):
    school, root, teacher, course = setup_school(client, login, register)
    existing = register("gia@example.com")
    r = client.post(f"/api/schools/{school['id']}/students", json={
        "name": "Gia", "email": "gia@example.com", "course_ids": [course["id"]]}, headers=root)
    assert r.json()["status"] == "enrolled" and r.json()["email_sent"]
    assert [c["name"] for c in client.get("/api/me/courses", headers=existing).json()] == ["Hip hop"]
    # Un insegnante non diventa studente.
    r = client.post(f"/api/schools/{school['id']}/students", json={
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
