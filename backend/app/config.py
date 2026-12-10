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
    # In produzione i video devono essere https (iOS blocca http).
    allow_http_video: bool = False
    cors_origins: str = ""


@lru_cache
def get_settings() -> Settings:
    return Settings()
