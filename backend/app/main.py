from contextlib import asynccontextmanager

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from sqlalchemy import delete, inspect, select, text

from . import models  # noqa: F401  (registra le tabelle)
from .config import get_settings
from .db import Base, SessionLocal, engine
from .models import Enrollment, Membership, School, User, default_document_type
from .routers import auth, courses, documents, lessons, schools, student_invites
from .security import hash_password


def upgrade_schema() -> None:
    """Aggiunge le colonne nuove alle tabelle create da versioni precedenti."""
    columns = {c["name"] for c in inspect(engine).get_columns("lessons")}
    big = "BIGINT" if engine.dialect.name == "postgresql" else "INTEGER"
    with engine.begin() as conn:
        if "source" not in columns:
            conn.execute(text("ALTER TABLE lessons ADD COLUMN source VARCHAR(10) DEFAULT 'link' NOT NULL"))
        if "video_file" not in columns:
            conn.execute(text("ALTER TABLE lessons ADD COLUMN video_file VARCHAR(80)"))
        if "video_size" not in columns:
            conn.execute(text(f"ALTER TABLE lessons ADD COLUMN video_size {big}"))
        if engine.dialect.name == "postgresql":
            conn.execute(text("ALTER TABLE lessons ALTER COLUMN video_url DROP NOT NULL"))
        ecols = {c["name"] for c in inspect(engine).get_columns("enrollments")}
        if "visible_from" not in ecols:
            # Gli iscritti esistenti vedono le lezioni dal giorno in cui si sono iscritti.
            conn.execute(text("ALTER TABLE enrollments ADD COLUMN visible_from DATE"))
            day = "CAST(created_at AS DATE)" if engine.dialect.name == "postgresql" else "date(created_at)"
            conn.execute(text(f"UPDATE enrollments SET visible_from = {day} WHERE visible_from IS NULL"))
        mcols = {c["name"] for c in inspect(engine).get_columns("memberships")}
        if "active_until" not in mcols:
            conn.execute(text("ALTER TABLE memberships ADD COLUMN active_until DATE"))
        if inspect(engine).has_table("student_documents"):
            dcols = {c["name"] for c in inspect(engine).get_columns("student_documents")}
            if "ai_checked_at" not in dcols:
                ts = "TIMESTAMP WITH TIME ZONE" if engine.dialect.name == "postgresql" else "DATETIME"
                conn.execute(text(f"ALTER TABLE student_documents ADD COLUMN ai_checked_at {ts}"))
            if "ai_note" not in dcols:
                conn.execute(text("ALTER TABLE student_documents ADD COLUMN ai_note VARCHAR(500) DEFAULT '' NOT NULL"))
            if "reviewed_by_ai" not in dcols:
                conn.execute(text("ALTER TABLE student_documents ADD COLUMN reviewed_by_ai BOOLEAN DEFAULT FALSE NOT NULL"))
        icols = {c["name"] for c in inspect(engine).get_columns("invites")}
        ts = "TIMESTAMP WITH TIME ZONE" if engine.dialect.name == "postgresql" else "DATETIME"
        if "name" not in icols:
            conn.execute(text("ALTER TABLE invites ADD COLUMN name VARCHAR(120) DEFAULT '' NOT NULL"))
        if "email" not in icols:
            conn.execute(text("ALTER TABLE invites ADD COLUMN email VARCHAR(255) DEFAULT '' NOT NULL"))
        if "email_sent_at" not in icols:
            conn.execute(text(f"ALTER TABLE invites ADD COLUMN email_sent_at {ts}"))
        if "created_by_id" not in icols:
            conn.execute(text("ALTER TABLE invites ADD COLUMN created_by_id INTEGER REFERENCES users(id) ON DELETE SET NULL"))
        # Il ruolo admin è solo del gestore: gli admin di scuola diventano insegnanti.
        conn.execute(text("UPDATE memberships SET role = 'teacher' WHERE role = 'admin'"))
        conn.execute(text("UPDATE invites SET role = 'teacher' WHERE role = 'admin'"))


def bootstrap() -> None:
    new_documents = not inspect(engine).has_table("document_types")
    Base.metadata.create_all(engine)
    upgrade_schema()
    if new_documents:
        # Prima volta con i documenti: ogni scuola chiede il certificato medico.
        with SessionLocal() as db:
            for school in db.scalars(select(School)):
                db.add(default_document_type(school.id))
            db.commit()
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
        # Il gestore vede già tutto: niente ruoli o iscrizioni nelle singole scuole.
        owners = select(User.id).where(User.is_superadmin.is_(True))
        db.execute(delete(Membership).where(Membership.user_id.in_(owners)))
        db.execute(delete(Enrollment).where(Enrollment.user_id.in_(owners)))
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

for r in (
    auth.router, schools.router, courses.router, lessons.router, documents.router,
    student_invites.router,
):
    app.include_router(r, prefix="/api")


@app.get("/api/health")
def health():
    return {"ok": True}
