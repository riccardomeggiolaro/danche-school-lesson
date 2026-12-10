from contextlib import asynccontextmanager

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from sqlalchemy import select

from . import models  # noqa: F401  (registra le tabelle)
from .config import get_settings
from .db import Base, SessionLocal, engine
from .models import User
from .routers import auth, courses, lessons, schools
from .security import hash_password


def bootstrap() -> None:
    Base.metadata.create_all(engine)
    s = get_settings()
    if not (s.superadmin_email and s.superadmin_password):
        return
    with SessionLocal() as db:
        email = s.superadmin_email.lower()
        user = db.scalar(select(User).where(User.email == email))
        if user is None:
            db.add(User(
                email=email,
                name="Gestore",
                password_hash=hash_password(s.superadmin_password),
                is_superadmin=True,
            ))
        elif not user.is_superadmin:
            user.is_superadmin = True
        db.commit()


@asynccontextmanager
async def lifespan(_: FastAPI):
    bootstrap()
    yield


app = FastAPI(title="Lezioni video", version="0.1.0", lifespan=lifespan)

origins = [o.strip() for o in get_settings().cors_origins.split(",") if o.strip()]
if origins:
    app.add_middleware(
        CORSMiddleware, allow_origins=origins, allow_methods=["*"], allow_headers=["*"]
    )

for r in (auth.router, schools.router, courses.router, lessons.router):
    app.include_router(r, prefix="/api")


@app.get("/api/health")
def health():
    return {"ok": True}
