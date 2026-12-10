import os
import shutil

os.environ["DATABASE_URL"] = "sqlite:///./test.db"
os.environ["SUPERADMIN_EMAIL"] = "root@example.com"
os.environ["SUPERADMIN_PASSWORD"] = "rootpassword"
os.environ["MEDIA_DIR"] = "./test-media"

import pytest  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402

from app.db import Base, engine  # noqa: E402
from app.main import app  # noqa: E402


@pytest.fixture()
def client():
    Base.metadata.drop_all(engine)
    with TestClient(app) as c:
        yield c
    Base.metadata.drop_all(engine)
    shutil.rmtree("./test-media", ignore_errors=True)


def auth(token: str) -> dict:
    return {"Authorization": f"Bearer {token}"}


@pytest.fixture()
def login(client):
    def _login(email: str, password: str) -> dict:
        r = client.post("/api/auth/login", json={"email": email, "password": password})
        assert r.status_code == 200, r.text
        return auth(r.json()["access_token"])
    return _login


@pytest.fixture()
def register(client):
    def _register(email: str, **extra) -> dict:
        body = {"email": email, "password": "password123", "name": email.split("@")[0], **extra}
        r = client.post("/api/auth/register", json=body)
        assert r.status_code == 201, r.text
        return auth(r.json()["access_token"])
    return _register
