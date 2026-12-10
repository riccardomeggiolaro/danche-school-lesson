VIDEO = "https://cdn.example.com/lezioni/lezione-1.mp4?token=abc"


def setup_school(client, login, register):
    root = login("root@example.com", "rootpassword")
    school = client.post("/api/schools", json={"name": "Scuola Danza"}, headers=root).json()
    inv = client.post(
        f"/api/schools/{school['id']}/invites", json={"role": "admin"}, headers=root
    ).json()
    admin = register("admin@example.com", invite_code=inv["code"].lower())
    inv_t = client.post(
        f"/api/schools/{school['id']}/invites", json={"role": "teacher"}, headers=admin
    ).json()
    teacher = register("teacher@example.com", invite_code=inv_t["code"])
    course = client.post(
        f"/api/schools/{school['id']}/courses", json={"name": "Hip hop"}, headers=teacher
    ).json()
    return school, admin, teacher, course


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
        "title": "Lezione 1", "lesson_date": "2026-12-01", "video_url": VIDEO,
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
        "title": "x", "lesson_date": "2026-12-01", "video_url": VIDEO,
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
    inv = client.post(f"/api/schools/{other['id']}/invites", json={"role": "teacher"}, headers=root).json()
    other_teacher = register("other@example.com", invite_code=inv["code"])
    r = client.post(f"/api/courses/{course['id']}/lessons", json={
        "title": "x", "lesson_date": "2026-12-01", "video_url": VIDEO,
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
            "title": "x", "lesson_date": "2026-12-01", "video_url": bad,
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
            "title": "x", "lesson_date": "2026-12-01", "video_url": url,
        }, headers=teacher)
        assert r.status_code == 201, r.text
        assert r.json()["video_kind"] == kind
        play = client.get(f"/api/lessons/{r.json()['id']}/play", headers=teacher).json()
        assert play["kind"] == kind and play["original_url"] == url


def test_last_admin_protected(client, login, register):
    school, admin, teacher, course = setup_school(client, login, register)
    me = client.get("/api/me", headers=admin).json()
    r = client.put(
        f"/api/schools/{school['id']}/members/{me['id']}", json={"role": "teacher"}, headers=admin
    )
    assert r.status_code == 400


def test_teacher_cannot_join_as_student(client, login, register):
    _, _, teacher, course = setup_school(client, login, register)
    r = client.post("/api/courses/join", json={"code": course["enroll_code"]}, headers=teacher)
    assert r.status_code == 400


def test_register_with_course_code(client, login, register):
    _, _, _, course = setup_school(client, login, register)
    student = register("s2@example.com", course_code=course["enroll_code"])
    assert len(client.get("/api/me/courses", headers=student).json()) == 1
