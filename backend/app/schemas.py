from datetime import date, datetime
from typing import Literal

from pydantic import BaseModel, ConfigDict, EmailStr, Field, field_validator

from .models import Role


class ORM(BaseModel):
    model_config = ConfigDict(from_attributes=True)


# --- auth ---------------------------------------------------------------

class RegisterIn(BaseModel):
    email: EmailStr
    password: str = Field(min_length=8, max_length=128)
    name: str = Field(min_length=1, max_length=120)
    # Facoltativi: chi arriva con un invito o un codice corso entra subito.
    invite_code: str | None = None
    course_code: str | None = None


class LoginIn(BaseModel):
    email: EmailStr
    password: str


class TokenOut(BaseModel):
    access_token: str
    token_type: str = "bearer"


class MembershipOut(BaseModel):
    school_id: int
    school_name: str
    role: Role
    # Solo studenti: ultimo giorno di abbonamento (None = senza limite).
    active_until: date | None = None


class MeOut(BaseModel):
    id: int
    email: str
    name: str
    is_superadmin: bool
    memberships: list[MembershipOut]


class CodeIn(BaseModel):
    code: str = Field(min_length=4, max_length=32)


# --- scuole -------------------------------------------------------------

class SchoolIn(BaseModel):
    name: str = Field(min_length=1, max_length=160)


class SchoolOut(ORM):
    id: int
    name: str


class MemberOut(BaseModel):
    user_id: int
    name: str
    email: str
    role: Role


class RoleIn(BaseModel):
    role: Role

    @field_validator("role")
    @classmethod
    def no_admin(cls, v: Role) -> Role:
        if v == Role.admin:
            raise ValueError("Il ruolo admin è riservato al gestore della piattaforma")
        return v


class InviteIn(BaseModel):
    name: str = Field(min_length=1, max_length=120)
    email: EmailStr
    role: Role = Role.teacher
    note: str = Field(default="", max_length=255)

    @field_validator("role")
    @classmethod
    def teacher_only(cls, v: Role) -> Role:
        if v == Role.student:
            raise ValueError("Gli studenti entrano con il codice del corso")
        if v == Role.admin:
            raise ValueError("Il ruolo admin è riservato al gestore della piattaforma")
        return v


class InviteOut(BaseModel):
    id: int
    school_id: int
    role: Role
    code: str
    note: str
    name: str
    email: str
    expires_at: datetime
    expired: bool
    used_at: datetime | None
    email_sent_at: datetime | None
    # Link da condividere (es. su WhatsApp) se l'email non arriva.
    link: str
    # L'email ha già un account: deve solo accettare l'invito nell'app.
    existing_account: bool = False


class NewInviteOut(BaseModel):
    email_sent: bool
    # Perché l'email non è partita (se email_sent è falso).
    email_error: str | None = None
    invite: InviteOut


class MyInviteOut(BaseModel):
    """Invito da insegnante ricevuto da chi ha già un account."""

    id: int
    school_id: int
    school_name: str
    role: Role
    invited_by: str
    expires_at: datetime


# --- corsi --------------------------------------------------------------

class CourseIn(BaseModel):
    name: str = Field(min_length=1, max_length=160)
    description: str = Field(default="", max_length=4000)


class CoursePatch(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=160)
    description: str | None = Field(default=None, max_length=4000)


class CourseOut(BaseModel):
    id: int
    school_id: int
    school_name: str
    name: str
    description: str
    my_role: Role
    lesson_count: int
    # Solo per admin e insegnanti.
    enroll_code: str | None = None


class StudentOut(BaseModel):
    user_id: int
    name: str
    email: str
    enrolled_at: datetime
    visible_from: date


class VisibleFromIn(BaseModel):
    visible_from: date


class SchoolStudentOut(BaseModel):
    user_id: int
    name: str
    email: str
    course_ids: list[int]
    # Per corso: da che giorno lo studente vede le lezioni.
    visible_from: dict[int, date] = {}
    active_until: date | None = None
    # Documenti obbligatori mancanti, rifiutati o scaduti.
    docs_todo: int = 0
    # Documenti caricati in attesa di convalida.
    docs_pending: int = 0
    # Documenti validi che scadono entro 30 giorni.
    docs_expiring: int = 0


class SubscriptionIn(BaseModel):
    active_until: date | None = None


class NewStudentIn(BaseModel):
    name: str = Field(min_length=1, max_length=120)
    email: EmailStr
    course_ids: list[int] = Field(min_length=1)
    # Da che giorno vede le lezioni dei corsi (default: oggi).
    visible_from: date | None = None
    # Fine abbonamento (None = senza scadenza).
    active_until: date | None = None


class StudentInviteOut(BaseModel):
    id: int
    school_id: int
    name: str
    email: str
    code: str
    course_ids: list[int]
    visible_from: date | None
    active_until: date | None
    expires_at: datetime
    expired: bool
    email_sent_at: datetime | None
    # Link da condividere (es. su WhatsApp) se l'email non arriva.
    link: str
    # L'email ha già un account: deve solo accettare l'invito nell'app.
    existing_account: bool = False


class NewStudentOut(BaseModel):
    # "invited": invito creato (anche per chi ha già un account: lo accetta nell'app);
    # "enrolled": era già studente della scuola, aggiunto ai corsi.
    status: Literal["invited", "enrolled"]
    email_sent: bool
    # Perché l'email non è partita (se email_sent è falso).
    email_error: str | None = None
    invite: StudentInviteOut | None = None


class InviteLookupOut(BaseModel):
    # role "teacher": invito da insegnante (senza corsi).
    role: str = "student"
    name: str = ""
    email: str = ""
    school_name: str
    course_names: list[str] = []
    # Ha già un account: deve accedere e accettare, non registrarsi.
    existing_account: bool = False


class AccountLookupOut(BaseModel):
    """Per il modulo "Nuovo studente": l'email ha già un account?"""

    exists: bool
    name: str = ""
    # Ruolo che ha già in questa scuola (student/teacher/admin), se ne ha uno.
    role_here: str | None = None


class MyStudentInviteOut(BaseModel):
    """Invito ricevuto da chi ha già un account: lo accetta o rifiuta nell'app."""

    id: int
    school_id: int
    school_name: str
    course_names: list[str]
    invited_by: str
    expires_at: datetime


# --- documenti ----------------------------------------------------------

class DocumentTypeIn(BaseModel):
    name: str = Field(min_length=1, max_length=120)
    required: bool = True
    has_expiry: bool = True


class DocumentTypePatch(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=120)
    required: bool | None = None
    has_expiry: bool | None = None


class DocumentTypeOut(ORM):
    id: int
    school_id: int
    name: str
    required: bool
    has_expiry: bool


class DocumentOut(BaseModel):
    id: int
    original_name: str
    size: int
    uploaded_at: datetime
    expires_on: date | None
    reject_reason: str
    reviewed_at: datetime | None
    # Esito del controllo automatico.
    reviewed_by_ai: bool = False
    ai_note: str = ""
    # Il controllo automatico non ha ancora risposto.
    ai_checking: bool = False


class DocSlotOut(BaseModel):
    """Un documento richiesto con lo stato per uno studente."""

    type: DocumentTypeOut
    # missing | pending | rejected | expired | expiring | valid
    state: str
    document: DocumentOut | None = None


class SchoolDocsOut(BaseModel):
    school_id: int
    school_name: str
    active_until: date | None
    slots: list[DocSlotOut]


class ApproveIn(BaseModel):
    expires_on: date | None = None


class RejectIn(BaseModel):
    reason: str = Field(min_length=1, max_length=255)


class FileLinkOut(BaseModel):
    url: str
    content_type: str


# --- lezioni ------------------------------------------------------------

class LessonIn(BaseModel):
    title: str = Field(min_length=1, max_length=200)
    description: str = Field(default="", max_length=4000)
    lesson_date: date
    # "link": serve video_url. "upload": il file si carica dopo con PUT /lessons/{id}/video.
    source: Literal["link", "upload"] = "link"
    video_url: str | None = Field(default=None, min_length=8, max_length=4000)


class LessonPatch(BaseModel):
    title: str | None = Field(default=None, min_length=1, max_length=200)
    description: str | None = Field(default=None, max_length=4000)
    lesson_date: date | None = None
    # Passare a "link" con un video_url elimina l'eventuale file caricato.
    source: Literal["link", "upload"] | None = None
    video_url: str | None = Field(default=None, min_length=8, max_length=4000)


class LessonOut(BaseModel):
    id: int
    course_id: int
    title: str
    description: str
    lesson_date: date
    created_at: datetime
    source: str
    # mp4 | hls | youtube | vimeo | drive | web | upload; None = video non ancora caricato
    video_kind: str | None
    # Solo per admin e insegnanti (per modificarla).
    video_url: str | None = None
    video_size: int | None = None
    # Solo studenti: lezione successiva alla fine dell'abbonamento.
    locked: bool = False


class PlaybackOut(BaseModel):
    # Per i video caricati è un percorso relativo al server (/api/...).
    url: str
    kind: str  # mp4 | hls | youtube | vimeo | drive | web
    video_id: str | None = None
    # Link originale, per aprirlo fuori dall'app se il servizio non si lascia incorporare.
    original_url: str | None = None
