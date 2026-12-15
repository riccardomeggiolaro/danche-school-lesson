import pytest

from .test_flow import setup_school


@pytest.fixture()
def outbox(monkeypatch):
    sent = []
    import app.routers.schools as sc
    monkeypatch.setattr(sc, "send_mail", lambda to, subject, text: sent.append((to, subject, text)))
    return sent


def test_admin_invites_new_teacher(client, login, register, outbox):
    school, root, teacher, course = setup_school(client, login, register)
    sid = school["id"]
    body = {"name": "Nuova Insegnante", "email": "Nuova.Ins@Example.com"}
    assert client.post(f"/api/schools/{sid}/invites", json=body, headers=teacher).status_code == 403

    r = client.post(f"/api/schools/{sid}/invites", json=body, headers={**root, "Host": "scuola.example"})
    assert r.status_code == 201, r.text
    out = r.json()
    assert out["email_sent"] is True
    inv = out["invite"]
    code = inv["code"]
    assert inv["email"] == "nuova.ins@example.com" and inv["role"] == "teacher"
    assert inv["link"] == f"http://scuola.example/?invito={code}" and not inv["existing_account"]
    to, subject, text = outbox[-1]
    assert to == "nuova.ins@example.com" and code in text and inv["link"] in text
    assert "insegnante" in subject and "password" in text

    # Reinviare per la stessa email aggiorna lo stesso invito.
    again = client.post(f"/api/schools/{sid}/invites", json=body, headers=root).json()["invite"]
    assert again["id"] == inv["id"] and again["code"] == code
    pending = [i for i in client.get(f"/api/schools/{sid}/invites", headers=root).json() if not i["used_at"]]
    assert [i["email"] for i in pending] == ["nuova.ins@example.com"]

    look = client.get("/api/student-invites/lookup", params={"code": code}).json()
    assert look["role"] == "teacher" and look["name"] == "Nuova Insegnante"
    assert look["email"] == "nuova.ins@example.com" and look["existing_account"] is False

    # Con un'altra email non vale.
    r = client.post("/api/auth/register", json={
        "email": "altra@example.com", "password": "password123", "name": "x", "course_code": code})
    assert r.status_code == 400
    r = client.post("/api/auth/register", json={
        "email": "nuova.ins@example.com", "password": "password123", "name": "N", "course_code": code})
    assert r.status_code == 201, r.text
    me = client.get("/api/me", headers={"Authorization": "Bearer " + r.json()["access_token"]}).json()
    assert [(m["school_id"], m["role"]) for m in me["memberships"]] == [(sid, "teacher")]

    # Già insegnante: non si invita di nuovo.
    assert client.post(f"/api/schools/{sid}/invites", json=body, headers=root).status_code == 400


def test_existing_user_accepts_teacher_invite_in_app(client, login, register, outbox):
    school, root, teacher, course = setup_school(client, login, register)
    sid = school["id"]
    user = register("gia@example.com")
    out = client.post(f"/api/schools/{sid}/invites",
                      json={"name": "Altro nome", "email": "gia@example.com"}, headers=root).json()
    inv = out["invite"]
    assert inv["existing_account"] and inv["name"] == "gia"
    to, subject, text = outbox[-1]
    assert "Accetta" in text and "registr" not in text.lower() and "password" not in text.lower()

    # Non è ancora nella scuola: deve accettare.
    assert client.get("/api/me", headers=user).json()["memberships"] == []
    mine = client.get("/api/me/invites", headers=user).json()
    assert [(m["school_name"], m["role"]) for m in mine] == [("Scuola Danza", "teacher")]
    assert mine[0]["invited_by"]
    # Gli altri non possono accettarlo.
    other = register("altro@example.com")
    assert client.post(f"/api/me/invites/{inv['id']}/accept", headers=other).status_code == 404
    assert client.post(f"/api/me/invites/{inv['id']}/accept", headers=user).status_code == 204
    me = client.get("/api/me", headers=user).json()
    assert [(m["school_id"], m["role"]) for m in me["memberships"]] == [(sid, "teacher")]
    assert client.get("/api/me/invites", headers=user).json() == []


def test_decline_resend_and_revoke(client, login, register, outbox):
    school, root, teacher, course = setup_school(client, login, register)
    sid = school["id"]
    user = register("no@example.com")
    inv = client.post(f"/api/schools/{sid}/invites",
                      json={"name": "No", "email": "no@example.com"}, headers=root).json()["invite"]
    assert client.post(f"/api/me/invites/{inv['id']}/decline", headers=user).status_code == 204
    assert client.get("/api/me", headers=user).json()["memberships"] == []
    assert all(i["used_at"] for i in client.get(f"/api/schools/{sid}/invites", headers=root).json())

    inv = client.post(f"/api/schools/{sid}/invites",
                      json={"name": "Eva", "email": "eva@example.com"}, headers=root).json()["invite"]
    n = len(outbox)
    r = client.post(f"/api/invites/{inv['id']}/resend", headers=root)
    assert r.status_code == 200 and r.json()["email_sent"] and len(outbox) == n + 1
    assert client.post(f"/api/invites/{inv['id']}/resend", headers=teacher).status_code == 403
    assert client.delete(f"/api/invites/{inv['id']}", headers=root).status_code == 204
    assert client.get("/api/student-invites/lookup", params={"code": inv["code"]}).status_code == 404


def test_student_of_school_cannot_be_invited_as_teacher(client, login, register, outbox):
    school, root, teacher, course = setup_school(client, login, register)
    sid = school["id"]
    student = register("st@example.com", course_code=course["enroll_code"])
    r = client.post(f"/api/schools/{sid}/invites",
                    json={"name": "St", "email": "st@example.com"}, headers=root)
    assert r.status_code == 400 and "studente" in r.json()["detail"]
    # Neanche con un invito fatto prima che diventasse studente.
    later = register("later@example.com")
    inv = client.post(f"/api/schools/{sid}/invites",
                      json={"name": "L", "email": "later@example.com"}, headers=root).json()["invite"]
    assert client.post("/api/courses/join", json={"code": course["enroll_code"]},
                       headers=later).status_code < 300
    assert client.post(f"/api/me/invites/{inv['id']}/accept", headers=later).status_code == 400
    me = client.get("/api/me", headers=later).json()
    assert [m["role"] for m in me["memberships"]] == ["student"]
    # Studente di un'altra scuola: si può invitare.
    other = client.post("/api/schools", json={"name": "Altra"}, headers=root).json()
    r = client.post(f"/api/schools/{other['id']}/invites",
                    json={"name": "St", "email": "st@example.com"}, headers=root)
    assert r.status_code == 201
    # Il gestore non si invita.
    r = client.post(f"/api/schools/{sid}/invites",
                    json={"name": "R", "email": "root@example.com"}, headers=root)
    assert r.status_code == 400


def test_mail_failure_still_creates_invite(client, login, register):
    school, root, teacher, course = setup_school(client, login, register)
    out = client.post(f"/api/schools/{school['id']}/invites",
                      json={"name": "X", "email": "x2@example.com"}, headers=root).json()
    assert out["email_sent"] is False and out["email_error"] and out["invite"]["code"]
