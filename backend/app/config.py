from functools import lru_cache

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", extra="ignore")

    database_url: str = "sqlite:///./dev.db"
    jwt_secret: str = "cambia-questo-segreto"
    jwt_expire_hours: int = 24 * 30

    # Account creato all'avvio se non esiste: gestisce le scuole.
    superadmin_email: str | None = None
    superadmin_password: str | None = None

    invite_valid_days: int = 14

    # Video caricati dagli insegnanti.
    media_dir: str = "./media"
    max_upload_mb: int = 4096
    # Durata del link di riproduzione dei video caricati.
    stream_link_hours: int = 6
    cors_origins: str = ""


@lru_cache
def get_settings() -> Settings:
    return Settings()
