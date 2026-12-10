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

    # Email (es. Gmail: smtp.gmail.com, porta 587, utente = indirizzo Gmail,
    # password = "password per le app" di Google). Senza SMTP_USER non si
    # inviano email e l'insegnante condivide il codice a mano.
    smtp_host: str = "smtp.gmail.com"
    smtp_port: int = 587
    smtp_user: str = ""
    smtp_password: str = ""
    # Mittente mostrato; vuoto = smtp_user.
    smtp_from: str = ""
    mail_from_name: str = "Lezioni"
    # Indirizzo dell'app nei link delle email (es. https://lezioni.miodominio.it).
    # Vuoto = quello da cui l'insegnante sta usando l'app.
    public_url: str = ""

    # Controllo automatico dei documenti con Claude: vuota = solo controllo a mano.
    anthropic_api_key: str = ""
    ai_model: str = "claude-opus-5-5"


@lru_cache
def get_settings() -> Settings:
    return Settings()
