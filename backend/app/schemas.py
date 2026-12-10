from datetime import date, datetime
from urllib.parse import urlparse

from pydantic import BaseModel, ConfigDict, EmailStr, Field, field_validator

from .models import Role

VIDEO_EXTENSIONS = {".mp4": "mp4", ".m4v": "mp4", ".m3u8": "hls"}


def video_kind(url: str) -> str | None:
    path = urlparse(url).path.lower()
    for ext, kind in VIDEO_EXTENSIONS.items():
        if path.endswith(ext):
            return kind
    return None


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


class InviteIn(BaseModel):
    role: Role = Role.teacher
    note: str = Field(default="", max_length=255)

    @field_validator("role")
    @classmethod
    def staff_only(cls, v: Role) -> Role:
        if v == Role.student:
            raise ValueError("Gli studenti entrano con il codice del corso")
        return v


class InviteOut(ORM):
    id: int
    school_id: int
    role: Role
    code: str
    note: str
    expires_at: datetime
    used_at: datetime | None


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


# --- lezioni ------------------------------------------------------------

class LessonIn(BaseModel):
    title: str = Field(min_length=1, max_length=200)
    description: str = Field(default="", max_length=4000)
    lesson_date: date
    video_url: str = Field(min_length=8, max_length=4000)


class LessonPatch(BaseModel):
    title: str | None = Field(default=None, min_length=1, max_length=200)
    description: str | None = Field(default=None, max_length=4000)
    lesson_date: date | None = None
    video_url: str | None = Field(default=None, min_length=8, max_length=4000)


class LessonOut(BaseModel):
    id: int
    course_id: int
    title: str
    description: str
    lesson_date: date
    created_at: datetime
    # Solo per admin e insegnanti (per modificarla).
    video_url: str | None = None


class PlaybackOut(BaseModel):
    url: str
    kind: str  # "mp4" | "hls"
