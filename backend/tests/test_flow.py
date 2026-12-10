from datetime import date

TODAY = date.today().isoformat()
VIDEO = "https://cdn.example.com/lezioni/lezione-1.mp4?token=abc"


def setup_school(client, login, register):
    root = login("root@example.com", "rootpassword")
    school = client.post("/api/schools", json={"name": "Scuola Danza"}, headers=root).json()
    inv_t = client.post(
        f"/api/schools/{school['id']}/invites", json={"role": "teacher"}, headers=root
    ).json()
    teacher = register("teacher@example.com", invite_code=inv_t["code"].lower())
    course = client.post(
        f"/api/schools/{school['id']}/courses", json={"name": "Hip hop"}, headers=teacher
    ).json()
    return school, root, teacher, course


def add_student(client, register, email, school, teacher, *courses):
    """Lo studente entra con il codice della scuola; i corsi glieli dà l'insegnante."""
    student = register(email, school_code=school["enroll_code"])
    uid = client.get("/api/me", headers=student).json()["id"]
    for c in courses:
        r = client.put(f"/api/courses/{c['id']}/students/{uid}", headers=teacher)
        assert r.status_code == 204, r.text
    return student


def join_course(client, register, email, course):
    """Come add_student, ma ricava scuola e permessi dal gestore (per i test brevi)."""
    r = client.post("/api/auth/login", json={"email": "root@example.com", "password": "rootpassword"})
    root = {"Authorization": "Bearer " + r.json()["access_token"]}
    code = client.get(f"/api/schools/{course['school_id']}/enroll-code", headers=root).json()["code"]
    student = register(email, school_code=code)
    uid = client.get("/api/me", headers=student).json()["id"]
    assert client.put(f"/api/courses/{course['id']}/students/{uid}", headers=root).status_code == 204
    return student


def test_full_flow(client, login, register):
    school, admin, teacher, course = setup_school(client, login, register)
    assert school["enroll_code"] and "enroll_code" not in course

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

    # Studente: entra nella scuola con il codice, senza corsi.
    student = register("student@example.com")
    r = client.post("/api/schools/join", json={"code": school["enroll_code"].lower()}, headers=student)
    assert r.status_code == 201 and r.json()["school_name"] == "Scuola Danza"
    assert client.get("/api/me/courses", headers=student).json() == []
    assert client.get(f"/api/courses/{course['id']}/lessons", headers=student).status_code == 403
    # Una seconda volta: è già dentro.
    assert client.post("/api/schools/join", json={"code": school["enroll_code"]},
                       headers=student).status_code == 400
    # L'insegnante gli assegna il corso.
    uid = client.get("/api/me", headers=student).json()["id"]
    assert client.put(f"/api/courses/{course['id']}/students/{uid}", headers=teacher).status_code == 204

    lessons = client.get(f"/api/courses/{course['id']}/lessons", headers=student).json()
    assert len(lessons) == 1 and lessons[0]["video_url"] is None
    play = client.get(f"/api/lessons/{lesson['id']}/play", headers=student).json()
    assert (play["url"], play["kind"]) == (VIDEO, "mp4")

    mine = client.get("/api/me/courses", headers=student).json()
    assert [c["name"] for c in mine] == ["Hip hop"]
    assert mine[0]["my_role"] == "student"

    # Lo studente non può creare lezioni né vedere gli iscritti.
    r = client.post(f"/api/courses/{course['id']}/lessons", json={
        "title": "x", "lesson_date": TODAY, "video_url": VIDEO,
    }, headers=student)
    assert r.status_code == 403
    assert client.get(f"/api/courses/{course['id']}/students", headers=student).status_code == 403

    # Insegnanti e gestore vedono e rigenerano il codice; il vecchio smette di valere.
    url = f"/api/schools/{school['id']}/enroll-code"
    assert client.get(url, headers=teacher).json()["code"] == school["enroll_code"]
    assert client.get(url, headers=student).status_code == 403
    new = client.post(url, headers=teacher).json()["code"]
    assert new != school["enroll_code"]
    assert client.get(f"/api/lessons/{lesson['id']}/play", headers=student).status_code == 200
    other = register("other-student@example.com")
    assert client.post("/api/schools/join", json={"code": school["enroll_code"]}, headers=other).status_code == 400
    assert client.post("/api/courses/join", json={"code": new}, headers=other).status_code == 201

    # Lo studente esce dal corso.
    assert client.delete(f"/api/courses/{course['id']}/enrollment", headers=student).status_code == 204
    assert client.get(f"/api/lessons/{lesson['id']}/play", headers=student).status_code == 403


def test_other_school_isolated(client, login, register):
    school, admin, teacher, course = setup_school(client, login, register)
    root = login("root@example.com", "rootpassword")
    other = client.post("/api/schools", json={"name": "Altra"}, headers=root).json()
    inv = client.post(f"/api/schools/{other['id']}/invites", json={"role": "teacher"}, headers=root).json()
    other_teacher = register("other@example.com", invite_code=inv["code"])
    r = client.post(f"/api/courses/{course['id']}/lessons", json={
        "title": "x", "lesson_date": TODAY, "video_url": VIDEO,
    }, headers=other_teacher)
    assert r.status_code == 403
    assert client.get(f"/api/schools/{school['id']}/members", headers=other_teacher).status_code == 403
    # Un insegnante non gestisce gli inviti.
    assert client.post(
        f"/api/schools/{school['id']}/invites", json={"role": "teacher"}, headers=teacher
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
    r = client.post(f"/api/schools/{sid}/invites", json={"role": "admin"}, headers=root)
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
    inv = client.post(f"/api/schools/{other['id']}/invites", json={"role": "teacher"}, headers=root).json()
    t2 = register("t2@example.com", invite_code=inv["code"])
    assert client.delete(f"/api/courses/{c2['id']}", headers=t2).status_code == 204


def test_teacher_cannot_join_as_student(client, login, register):
    school, _, teacher, course = setup_school(client, login, register)
    r = client.post("/api/schools/join", json={"code": school["enroll_code"]}, headers=teacher)
    assert r.status_code == 400


def test_register_with_school_code(client, login, register):
    school, _, _, course = setup_school(client, login, register)
    student = register("s2@example.com", school_code=school["enroll_code"])
    me = client.get("/api/me", headers=student).json()
    assert [(m["school_name"], m["role"]) for m in me["memberships"]] == [("Scuola Danza", "student")]
    assert client.get("/api/me/courses", headers=student).json() == []
    # Il nome vecchio del campo funziona ancora; un codice sbagliato no.
    register("s3@example.com", course_code=school["enroll_code"])
    r = client.post("/api/auth/register", json={
        "email": "s4@example.com", "password": "password123", "name": "x", "school_code": "NOPE1234"})
    assert r.status_code == 400


def test_owner_has_no_school_roles(client, login, register):
    school, root, teacher, course = setup_school(client, login, register)
    inv = client.post(f"/api/schools/{school['id']}/invites", json={"role": "teacher"}, headers=root).json()
    r = client.post("/api/invites/accept", json={"code": inv["code"]}, headers=root)
    assert r.status_code == 400
    r = client.post("/api/schools/join", json={"code": school["enroll_code"]}, headers=root)
    assert r.status_code == 400
    assert client.get("/api/me", headers=root).json()["memberships"] == []


def test_teacher_manages_school_students(client, login, register):
    school, root, teacher, course = setup_school(client, login, register)
    sid = school["id"]
    other = client.post(f"/api/schools/{sid}/courses", json={"name": "Jazz"}, headers=teacher).json()
    student = add_student(client, register, "st@example.com", school, teacher, course)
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
