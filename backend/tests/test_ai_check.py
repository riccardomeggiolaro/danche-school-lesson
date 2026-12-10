from datetime import date, timedelta

import pytest

from app import ai_check

from .test_documents import PDF, _student
from .test_flow import setup_school

TODAY = date.today()


def reply(**kw):
    base = {"matches_type": True, "readable": True, "name_on_document": "doc",
            "name_matches": True, "issue_date": "", "expiry_date": "",
            "expiry_inferred": False, "verdict": "valid", "reason": "Certificato valido"}
    return {**base, **kw}


@pytest.fixture()
def claude(monkeypatch):
    answers = []
    seen = []
    monkeypatch.setattr(ai_check, "enabled", lambda: True)

    def fake(check):
        seen.append(check)
        a = answers.pop(0)
        if isinstance(a, Exception):
            raise a
        return a
    monkeypatch.setattr(ai_check, "ask_claude", fake)
    return answers, seen


def _upload(client, student, name="cert.pdf"):
    tid = client.get("/api/me/documents", headers=student).json()[0]["slots"][0]["type"]["id"]
    r = client.put(f"/api/document-types/{tid}/mine", params={"filename": name},
                   content=PDF, headers=student)
    assert r.status_code == 200, r.text
    # La risposta arriva prima del controllo (che gira in background).
    assert r.json()["state"] == "pending" and r.json()["document"]["ai_checking"]
    return client.get("/api/me/documents", headers=student).json()[0]["slots"][0]


def test_ai_approves_with_expiry(client, login, register, claude):
    answers, seen = claude
    school, root, teacher, course = setup_school(client, login, register)
    student, uid = _student(client, register, course)
    until = (TODAY + timedelta(days=200)).isoformat()
    answers.append(reply(expiry_date=until))
    slot = _upload(client, student)
    assert slot["state"] == "valid"
    assert slot["document"]["expires_on"] == until and slot["document"]["reviewed_by_ai"]
    assert seen[0].doc_type == "Certificato medico" and seen[0].has_expiry
    assert seen[0].student_name == "doc"


def test_ai_outcomes(client, login, register, claude):
    answers, _ = claude
    school, root, teacher, course = setup_school(client, login, register)
    student, uid = _student(client, register, course)
    past = (TODAY - timedelta(days=3))

    answers.append(reply(expiry_date=past.isoformat(), verdict="expired"))
    slot = _upload(client, student)
    assert slot["state"] == "rejected" and "Scaduto" in slot["document"]["reject_reason"]

    answers.append(reply(matches_type=False, verdict="wrong_document", reason="È una ricetta"))
    slot = _upload(client, student)
    assert slot["state"] == "rejected" and slot["document"]["reject_reason"] == "È una ricetta"

    # Nome diverso o scadenza mancante: resta all'insegnante, con una nota.
    answers.append(reply(name_matches=False, name_on_document="Mario Neri",
                         expiry_date=(TODAY + timedelta(days=30)).isoformat()))
    slot = _upload(client, student)
    assert slot["state"] == "pending" and "Mario Neri" in slot["document"]["ai_note"]
    assert not slot["document"]["ai_checking"]

    answers.append(reply())
    assert _upload(client, student)["state"] == "pending"

    # Errore del servizio: resta in attesa, l'insegnante convalida a mano.
    answers.append(ai_check.AiError("servizio non raggiungibile"))
    slot = _upload(client, student)
    assert slot["state"] == "pending" and "non riuscito" in slot["document"]["ai_note"]
    until = (TODAY + timedelta(days=100)).isoformat()
    r = client.post(f"/api/documents/{slot['document']['id']}/approve",
                    json={"expires_on": until}, headers=teacher)
    assert r.json()["state"] == "valid" and not r.json()["document"]["reviewed_by_ai"]


def test_inferred_expiry_note():
    check = ai_check.Check(path=None, doc_type="Certificato medico", has_expiry=True,
                           student_name="x", today=TODAY)
    d = ai_check.decide(reply(issue_date=TODAY.isoformat(),
                              expiry_date=(TODAY + timedelta(days=365)).isoformat(),
                              expiry_inferred=True), check)
    assert d.status == "approved" and "12 mesi" in d.note


def test_without_key_stays_manual(client, login, register):
    school, root, teacher, course = setup_school(client, login, register)
    student, uid = _student(client, register, course)
    tid = client.get("/api/me/documents", headers=student).json()[0]["slots"][0]["type"]["id"]
    r = client.put(f"/api/document-types/{tid}/mine", params={"filename": "c.pdf"},
                   content=PDF, headers=student)
    assert r.json()["state"] == "pending" and not r.json()["document"]["ai_checking"]
