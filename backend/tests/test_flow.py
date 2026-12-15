from datetime import date

TODAY = date.today().isoformat()
VIDEO = "https://cdn.example.com/lezioni/lezione-1.mp4?token=abc"


def setup_school(client, login, register):
    root = login("root@example.com", "rootpassword")
    school = client.post("/api/schools", json={"name": "Scuola Danza"}, headers=root).json()
    inv_t = client.post(
        f"/api/schools/{school['id']}/invites", json={"role": "teacher", "name": "Ins", "email": "teacher@example.com"}, headers=root
    ).json()["invite"]
    teacher = register("teacher@example.com", invite_code=inv_t["code"].lower())
    course = client.post(
        f"/api/schools/{school['id']}/courses", json={"name": "Hip hop"}, headers=teacher
    ).json()
    return school, root, teacher, course


def test_full_flow(client, login, register):
    school, admin, teacher, course = setup_school(client, login, register)
    assert course["enroll_code"]

    # L'invito è monouso.
    r = client.post("/api/auth/register", json={
        "email": "x@example.com", "password": "password123", "name": "x",
        "invite_code": "NOPE12345",
    })
    assert r.status_code == 400

    r = client.post(f"/api/courses/{course['id']}/lessons", json={
        "title": "Lezione 1", "lesson_date": TODAY, "video_url": VIDEO,
    }, headers=teacher)
    assert r.status_code == 201, r.text
    lesson = r.json()
    assert lesson["video_url"] == VIDEO

    # Studente: si iscrive col codice corso.
    student = register("student@example.com")
    assert client.get(f"/api/courses/{course['id']}/lessons", headers=student).status_code == 403
    r = client.post("/api/courses/join", json={"code": course["enroll_code"]}, headers=student)
    assert r.status_code == 201

    lessons = client.get(f"/api/courses/{course['id']}/lessons", headers=student).json()
    assert len(lessons) == 1 and lessons[0]["video_url"] is None
    play = client.get(f"/api/lessons/{lesson['id']}/play", headers=student).json()
    assert (play["url"], play["kind"]) == (VIDEO, "mp4")

    mine = client.get("/api/me/courses", headers=student).json()
    assert [c["name"] for c in mine] == ["Hip hop"]
    assert mine[0]["enroll_code"] is None and mine[0]["my_role"] == "student"

    # Lo studente non può creare lezioni né vedere gli iscritti.
    r = client.post(f"/api/courses/{course['id']}/lessons", json={
        "title": "x", "lesson_date": TODAY, "video_url": VIDEO,
    }, headers=student)
    assert r.status_code == 403
    assert client.get(f"/api/courses/{course['id']}/students", headers=student).status_code == 403

    # Rigenerare il codice non toglie gli iscritti.
    new = client.post(f"/api/courses/{course['id']}/regenerate-code", headers=teacher).json()
    assert new["enroll_code"] != course["enroll_code"]
    assert client.get(f"/api/lessons/{lesson['id']}/play", headers=student).status_code == 200
    r = client.post("/api/courses/join", json={"code": course["enroll_code"]}, headers=student)
    assert r.status_code == 400

    # Lo studente esce dal corso.
    assert client.delete(f"/api/courses/{course['id']}/enrollment", headers=student).status_code == 204
    assert client.get(f"/api/lessons/{lesson['id']}/play", headers=student).status_code == 403


def test_other_school_isolated(client, login, register):
    school, admin, teacher, course = setup_school(client, login, register)
    root = login("root@example.com", "rootpassword")
    other = client.post("/api/schools", json={"name": "Altra"}, headers=root).json()
    inv = client.post(f"/api/schools/{other['id']}/invites", json={"role": "teacher", "name": "Ins", "email": "other@example.com"}, headers=root).json()["invite"]
    other_teacher = register("other@example.com", invite_code=inv["code"])
    r = client.post(f"/api/courses/{course['id']}/lessons", json={
        "title": "x", "lesson_date": TODAY, "video_url": VIDEO,
    }, headers=other_teacher)
    assert r.status_code == 403
    assert client.get(f"/api/schools/{school['id']}/members", headers=other_teacher).status_code == 403
    # Un insegnante non gestisce gli inviti.
    assert client.post(
        f"/api/schools/{school['id']}/invites", json={"role": "teacher", "name": "Ins", "email": "x@example.com"}, headers=teacher
    ).status_code == 403


def test_video_url_validation(client, login, register):
    _, _, teacher, course = setup_school(client, login, register)
    for bad in ("http://x.com/a.mp4", "ftp://x/a.mp4", "non un link"):
        r = client.post(f"/api/courses/{course['id']}/lessons", json={
            "title": "x", "lesson_date": TODAY, "video_url": bad,
        }, headers=teacher)
        assert r.status_code == 422, bad
    cases = {
        "https://x.com/live/master.M3U8": "hls",
        "https://youtu.be/dQw4w9WgXcQ": "youtube",
        "https://drive.google.com/file/d/1AbCdEfGhIjKlMnOp/view?usp=sharing": "drive",
        "https://vimeo.com/123456789/abcdef1234": "vimeo",
        "https://onedrive.live.com/embed?resid=ABC": "web",
    }
    for url, kind in cases.items():
        r = client.post(f"/api/courses/{course['id']}/lessons", json={
            "title": "x", "lesson_date": TODAY, "video_url": url,
        }, headers=teacher)
        assert r.status_code == 201, r.text
        assert r.json()["video_kind"] == kind
        play = client.get(f"/api/lessons/{r.json()['id']}/play", headers=teacher).json()
        assert play["kind"] == kind and play["original_url"] == url


def test_no_school_admins(client, login, register):
    school, root, teacher, course = setup_school(client, login, register)
    sid = school["id"]
    r = client.post(f"/api/schools/{sid}/invites", json={"role": "admin", "name": "A", "email": "a@example.com"}, headers=root)
    assert r.status_code == 422
    me = client.get("/api/me", headers=teacher).json()
    r = client.put(f"/api/schools/{sid}/members/{me['id']}", json={"role": "admin"}, headers=root)
    assert r.status_code == 422
    r = client.put(f"/api/schools/{sid}/members/{me['id']}", json={"role": "student"}, headers=root)
    assert r.status_code == 200


def test_owner_manages_schools(client, login, register):
    school, root, teacher, course = setup_school(client, login, register)
    sid = school["id"]
    other = client.post("/api/schools", json={"name": "Altra"}, headers=root).json()
    client.post(f"/api/schools/{other['id']}/courses", json={"name": "Salsa"}, headers=root)
    # Il gestore vede i corsi di tutte le scuole.
    mine = client.get("/api/me/courses", headers=root).json()
    assert [(c["school_name"], c["name"]) for c in mine] == [("Altra", "Salsa"), ("Scuola Danza", "Hip hop")]
    # Solo il gestore rinomina ed elimina le scuole.
    assert client.patch(f"/api/schools/{sid}", json={"name": "X"}, headers=teacher).status_code == 403
    assert client.delete(f"/api/schools/{sid}", headers=teacher).status_code == 403
    r = client.patch(f"/api/schools/{sid}", json={"name": "Scuola Nuova"}, headers=root)
    assert r.json()["name"] == "Scuola Nuova"
    assert client.delete(f"/api/schools/{sid}", headers=root).status_code == 204
    assert client.get(f"/api/courses/{course['id']}", headers=root).status_code == 404
    # L'insegnante può eliminare i corsi della sua scuola.
    c2 = client.post(f"/api/schools/{other['id']}/courses", json={"name": "Tango"}, headers=root).json()
    inv = client.post(f"/api/schools/{other['id']}/invites", json={"role": "teacher", "name": "Ins", "email": "t2@example.com"}, headers=root).json()["invite"]
    t2 = register("t2@example.com", invite_code=inv["code"])
    assert client.delete(f"/api/courses/{c2['id']}", headers=t2).status_code == 204


def test_teacher_cannot_join_as_student(client, login, register):
    _, _, teacher, course = setup_school(client, login, register)
    r = client.post("/api/courses/join", json={"code": course["enroll_code"]}, headers=teacher)
    assert r.status_code == 400


def test_register_with_course_code(client, login, register):
    _, _, _, course = setup_school(client, login, register)
    student = register("s2@example.com", course_code=course["enroll_code"])
    assert len(client.get("/api/me/courses", headers=student).json()) == 1


def test_owner_has_no_school_roles(client, login, register):
    school, root, teacher, course = setup_school(client, login, register)
    inv = client.post(f"/api/schools/{school['id']}/invites", json={"role": "teacher", "name": "Ins", "email": "x@example.com"}, headers=root).json()["invite"]
    r = client.post("/api/invites/accept", json={"code": inv["code"]}, headers=root)
    assert r.status_code == 400
    r = client.post("/api/courses/join", json={"code": course["enroll_code"]}, headers=root)
    assert r.status_code == 400
    assert client.get("/api/me", headers=root).json()["memberships"] == []


def test_teacher_manages_school_students(client, login, register):
    school, root, teacher, course = setup_school(client, login, register)
    sid = school["id"]
    other = client.post(f"/api/schools/{sid}/courses", json={"name": "Jazz"}, headers=teacher).json()
    student = register("st@example.com", course_code=course["enroll_code"])
    sid_user = client.get("/api/me", headers=student).json()["id"]

    rows = client.get(f"/api/schools/{sid}/students", headers=teacher).json()
    assert [(r["email"], r["course_ids"]) for r in rows] == [("st@example.com", [course["id"]])]
    assert client.get(f"/api/schools/{sid}/students", headers=student).status_code == 403

    # Aggiunto a un altro corso e tolto dal primo: resta tra gli studenti della scuola.
    assert client.put(f"/api/courses/{other['id']}/students/{sid_user}", headers=teacher).status_code == 204
    assert client.delete(f"/api/courses/{course['id']}/students/{sid_user}", headers=teacher).status_code == 204
    rows = client.get(f"/api/schools/{sid}/students", headers=root).json()
    assert rows[0]["course_ids"] == [other["id"]]
    assert [c["name"] for c in client.get("/api/me/courses", headers=student).json()] == ["Jazz"]

    # Non si possono iscrivere insegnanti o persone di altre scuole.
    tid = client.get("/api/me", headers=teacher).json()["id"]
    assert client.put(f"/api/courses/{other['id']}/students/{tid}", headers=teacher).status_code == 404


def test_one_code_field_role_from_invite(client, login, register):
    """In registrazione c'è un solo codice: è l'invito a decidere il ruolo."""
    school, root, teacher, course = setup_school(client, login, register)
    inv = client.post(
        f"/api/schools/{school['id']}/invites", json={"role": "teacher", "name": "Ins", "email": "nuovo.ins@example.com"}, headers=root
    ).json()["invite"]

    look = client.get("/api/student-invites/lookup", params={"code": inv["code"]}).json()
    assert look["role"] == "teacher" and look["school_name"] == "Scuola Danza"

    # L'invito da insegnante nel campo unico del codice.
    r = client.post("/api/auth/register", json={
        "email": "nuovo.ins@example.com", "password": "password123", "name": "Ins",
        "course_code": inv["code"],
    })
    assert r.status_code == 201, r.text
    me = client.get("/api/me", headers={"Authorization": f"Bearer {r.json()['access_token']}"}).json()
    assert [(m["school_id"], m["role"]) for m in me["memberships"]] == [(school["id"], "teacher")]

    # Il codice del corso nello stesso campo: studente.
    r = client.post("/api/auth/register", json={
        "email": "stud@example.com", "password": "password123", "name": "Stud",
        "course_code": course["enroll_code"],
    })
    assert r.status_code == 201, r.text
    me = client.get("/api/me", headers={"Authorization": f"Bearer {r.json()['access_token']}"}).json()
    assert [m["role"] for m in me["memberships"]] == ["student"]

    r = client.post("/api/auth/register", json={
        "email": "boh@example.com", "password": "password123", "name": "Boh",
        "course_code": "NONESISTE1",
    })
    assert r.status_code == 400


def test_existing_user_uses_teacher_invite_from_app(client, login, register):
    """Chi ha già un account usa l'invito da insegnante con "Ho un codice"."""
    school, root, teacher, course = setup_school(client, login, register)
    user = register("gia.registrato@example.com")
    inv = client.post(
        f"/api/schools/{school['id']}/invites", json={"role": "teacher", "name": "Ins", "email": "gia.registrato@example.com"}, headers=root
    ).json()["invite"]
    r = client.post("/api/courses/join", json={"code": inv["code"]}, headers=user)
    assert r.status_code == 201, r.text
    assert r.json()["role"] == "teacher"
    me = client.get("/api/me", headers=user).json()
    assert [m["role"] for m in me["memberships"]] == ["teacher"]
    # Monouso.
    other = register("altro@example.com")
    assert client.post("/api/courses/join", json={"code": inv["code"]}, headers=other).status_code == 400
