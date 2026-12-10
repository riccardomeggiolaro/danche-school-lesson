"""Invio email via SMTP (pensato per Gmail con una "password per le app")."""

import smtplib
import ssl
from email.message import EmailMessage
from email.utils import formataddr

from .config import get_settings


class MailError(Exception):
    pass


def mail_enabled() -> bool:
    s = get_settings()
    return bool(s.smtp_user and s.smtp_password and s.smtp_host)


def send_mail(to: str, subject: str, text: str) -> None:
    """Invia un'email di solo testo. Solleva MailError se non riesce."""
    s = get_settings()
    if not mail_enabled():
        raise MailError("invio email non configurato sul server")
    msg = EmailMessage()
    msg["From"] = formataddr((s.mail_from_name, s.smtp_from or s.smtp_user))
    msg["To"] = to
    msg["Subject"] = subject
    msg.set_content(text)
    try:
        if s.smtp_port == 465:
            with smtplib.SMTP_SSL(s.smtp_host, s.smtp_port, timeout=15,
                                  context=ssl.create_default_context()) as smtp:
                smtp.login(s.smtp_user, s.smtp_password)
                smtp.send_message(msg)
        else:
            with smtplib.SMTP(s.smtp_host, s.smtp_port, timeout=15) as smtp:
                smtp.starttls(context=ssl.create_default_context())
                smtp.login(s.smtp_user, s.smtp_password)
                smtp.send_message(msg)
    except smtplib.SMTPAuthenticationError as e:
        raise MailError("accesso a Gmail rifiutato: controlla SMTP_USER e la password per le app") from e
    except (smtplib.SMTPException, OSError) as e:
        raise MailError(f"invio non riuscito ({e.__class__.__name__})") from e
