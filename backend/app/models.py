import enum
from datetime import date, datetime, timezone

from sqlalchemy import (
    BigInteger,
    Boolean,
    Date,
    DateTime,
    Enum,
    ForeignKey,
    String,
    Text,
    UniqueConstraint,
)
from sqlalchemy.orm import Mapped, mapped_column, relationship

from .db import Base


def utcnow() -> datetime:
    return datetime.now(timezone.utc)


class Role(str, enum.Enum):
    admin = "admin"
    teacher = "teacher"
    student = "student"


STAFF_ROLES = (Role.admin, Role.teacher)


class User(Base):
    __tablename__ = "users"

    id: Mapped[int] = mapped_column(primary_key=True)
    email: Mapped[str] = mapped_column(String(255), unique=True, index=True)
    name: Mapped[str] = mapped_column(String(120))
    password_hash: Mapped[str] = mapped_column(String(255))
    is_superadmin: Mapped[bool] = mapped_column(Boolean, default=False)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)

    memberships: Mapped[list["Membership"]] = relationship(
        back_populates="user", cascade="all, delete-orphan"
    )


class School(Base):
    __tablename__ = "schools"

    id: Mapped[int] = mapped_column(primary_key=True)
    name: Mapped[str] = mapped_column(String(160))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)

    memberships: Mapped[list["Membership"]] = relationship(
        back_populates="school", cascade="all, delete-orphan"
    )
    courses: Mapped[list["Course"]] = relationship(
        back_populates="school", cascade="all, delete-orphan"
    )
    invites: Mapped[list["Invite"]] = relationship(cascade="all, delete-orphan")
    document_types: Mapped[list["DocumentType"]] = relationship(
        back_populates="school", cascade="all, delete-orphan"
    )
    student_invites: Mapped[list["StudentInvite"]] = relationship(
        cascade="all, delete-orphan", overlaps="school"
    )


class Membership(Base):
    """Ruolo di un utente in una scuola (uno per scuola)."""

    __tablename__ = "memberships"
    __table_args__ = (UniqueConstraint("user_id", "school_id"),)

    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    school_id: Mapped[int] = mapped_column(ForeignKey("schools.id", ondelete="CASCADE"))
    role: Mapped[Role] = mapped_column(Enum(Role, name="role"))
    # Solo studenti: l'abbonamento vale fino a questo giorno compreso. Le lezioni
    # con data successiva restano bloccate; None = nessun limite.
    active_until: Mapped[date | None] = mapped_column(Date, nullable=True)

    user: Mapped[User] = relationship(back_populates="memberships")
    school: Mapped[School] = relationship(back_populates="memberships")


class Course(Base):
    __tablename__ = "courses"

    id: Mapped[int] = mapped_column(primary_key=True)
    school_id: Mapped[int] = mapped_column(ForeignKey("schools.id", ondelete="CASCADE"))
    name: Mapped[str] = mapped_column(String(160))
    description: Mapped[str] = mapped_column(Text, default="")
    enroll_code: Mapped[str] = mapped_column(String(16), unique=True, index=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)

    school: Mapped[School] = relationship(back_populates="courses")
    lessons: Mapped[list["Lesson"]] = relationship(
        back_populates="course", cascade="all, delete-orphan"
    )
    enrollments: Mapped[list["Enrollment"]] = relationship(
        back_populates="course", cascade="all, delete-orphan"
    )


class Enrollment(Base):
    __tablename__ = "enrollments"
    __table_args__ = (UniqueConstraint("user_id", "course_id"),)

    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    course_id: Mapped[int] = mapped_column(ForeignKey("courses.id", ondelete="CASCADE"))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    # Lo studente vede solo le lezioni con data da questo giorno in poi.
    # Di default il giorno dell'iscrizione; l'insegnante può cambiarlo.
    visible_from: Mapped[date] = mapped_column(Date, default=date.today)

    user: Mapped[User] = relationship()
    course: Mapped[Course] = relationship(back_populates="enrollments")


class Lesson(Base):
    __tablename__ = "lessons"

    id: Mapped[int] = mapped_column(primary_key=True)
    course_id: Mapped[int] = mapped_column(ForeignKey("courses.id", ondelete="CASCADE"))
    title: Mapped[str] = mapped_column(String(200))
    description: Mapped[str] = mapped_column(Text, default="")
    lesson_date: Mapped[date] = mapped_column(Date, index=True)
    # "link": video su un servizio esterno (video_url).
    # "upload": file caricato sul server (video_file, dentro MEDIA_DIR/videos).
    # Né il link né il file vengono elencati agli studenti: li dà solo
    # l'endpoint di riproduzione.
    source: Mapped[str] = mapped_column(String(10), default="link")
    video_url: Mapped[str | None] = mapped_column(Text, nullable=True)
    video_file: Mapped[str | None] = mapped_column(String(80), nullable=True)
    video_size: Mapped[int | None] = mapped_column(BigInteger, nullable=True)
    created_by_id: Mapped[int | None] = mapped_column(
        ForeignKey("users.id", ondelete="SET NULL"), nullable=True
    )
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)

    course: Mapped[Course] = relationship(back_populates="lessons")


class Invite(Base):
    """Insegnante invitato dal gestore: gli arriva un'email con il codice
    (monouso) per entrare nella scuola."""

    __tablename__ = "invites"

    id: Mapped[int] = mapped_column(primary_key=True)
    school_id: Mapped[int] = mapped_column(ForeignKey("schools.id", ondelete="CASCADE"))
    role: Mapped[Role] = mapped_column(Enum(Role, name="role"))
    code: Mapped[str] = mapped_column(String(24), unique=True, index=True)
    note: Mapped[str] = mapped_column(String(255), default="")
    name: Mapped[str] = mapped_column(String(120), default="")
    # Solo chi ha questa email può usare il codice (vuota nei vecchi inviti anonimi).
    email: Mapped[str] = mapped_column(String(255), default="", index=True)
    email_sent_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    created_by_id: Mapped[int | None] = mapped_column(
        ForeignKey("users.id", ondelete="SET NULL"), nullable=True
    )
    expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    used_by_id: Mapped[int | None] = mapped_column(
        ForeignKey("users.id", ondelete="SET NULL"), nullable=True
    )
    used_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)

    school: Mapped[School] = relationship(overlaps="invites")


class DocumentType(Base):
    """Documento che la scuola chiede agli studenti (es. certificato medico)."""

    __tablename__ = "document_types"

    id: Mapped[int] = mapped_column(primary_key=True)
    school_id: Mapped[int] = mapped_column(ForeignKey("schools.id", ondelete="CASCADE"))
    name: Mapped[str] = mapped_column(String(120))
    required: Mapped[bool] = mapped_column(Boolean, default=True)
    has_expiry: Mapped[bool] = mapped_column(Boolean, default=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)

    school: Mapped[School] = relationship(back_populates="document_types")
    documents: Mapped[list["StudentDocument"]] = relationship(
        back_populates="doc_type", cascade="all, delete-orphan"
    )


class DocStatus(str, enum.Enum):
    pending = "pending"
    approved = "approved"
    rejected = "rejected"


class StudentDocument(Base):
    """Il file caricato da uno studente per un tipo di documento (uno per tipo)."""

    __tablename__ = "student_documents"
    __table_args__ = (UniqueConstraint("user_id", "doc_type_id"),)

    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    doc_type_id: Mapped[int] = mapped_column(ForeignKey("document_types.id", ondelete="CASCADE"))
    file: Mapped[str] = mapped_column(String(80))
    original_name: Mapped[str] = mapped_column(String(255), default="")
    size: Mapped[int] = mapped_column(BigInteger, default=0)
    status: Mapped[str] = mapped_column(String(10), default=DocStatus.pending.value)
    expires_on: Mapped[date | None] = mapped_column(Date, nullable=True)
    reject_reason: Mapped[str] = mapped_column(String(255), default="")
    uploaded_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    reviewed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    reviewed_by_id: Mapped[int | None] = mapped_column(
        ForeignKey("users.id", ondelete="SET NULL"), nullable=True
    )
    # Controllo automatico (Claude): esito/nota e se l'ha deciso lui.
    ai_checked_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    ai_note: Mapped[str] = mapped_column(String(500), default="")
    reviewed_by_ai: Mapped[bool] = mapped_column(Boolean, default=False)

    doc_type: Mapped[DocumentType] = relationship(back_populates="documents")
    user: Mapped[User] = relationship(foreign_keys=[user_id])


class StudentInvite(Base):
    """Studente registrato dall'insegnante: completa l'iscrizione con il codice."""

    __tablename__ = "student_invites"

    id: Mapped[int] = mapped_column(primary_key=True)
    school_id: Mapped[int] = mapped_column(ForeignKey("schools.id", ondelete="CASCADE"))
    name: Mapped[str] = mapped_column(String(120))
    email: Mapped[str] = mapped_column(String(255), index=True)
    code: Mapped[str] = mapped_column(String(24), unique=True, index=True)
    # Id dei corsi separati da virgola.
    course_ids: Mapped[str] = mapped_column(String(1000), default="")
    visible_from: Mapped[date | None] = mapped_column(Date, nullable=True)
    active_until: Mapped[date | None] = mapped_column(Date, nullable=True)
    expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    email_sent_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    created_by_id: Mapped[int | None] = mapped_column(
        ForeignKey("users.id", ondelete="SET NULL"), nullable=True
    )
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)

    school: Mapped[School] = relationship()

    @property
    def course_id_list(self) -> list[int]:
        return [int(x) for x in self.course_ids.split(",") if x]


def default_document_type(school_id: int) -> DocumentType:
    """Documento chiesto di default a ogni nuova scuola."""
    return DocumentType(
        school_id=school_id, name="Certificato medico", required=True, has_expiry=True
    )
