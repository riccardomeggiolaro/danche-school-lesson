"""File video caricati sul server."""

import os
import secrets
from pathlib import Path

from .config import get_settings

# Estensione -> tipo MIME. Solo formati che i player di Android, iOS e browser leggono.
VIDEO_TYPES = {
    ".mp4": "video/mp4",
    ".m4v": "video/mp4",
    ".mov": "video/quicktime",
    ".webm": "video/webm",
}


def videos_dir() -> Path:
    path = Path(get_settings().media_dir) / "videos"
    path.mkdir(parents=True, exist_ok=True)
    return path


def video_path(name: str) -> Path:
    # I nomi li generiamo noi, ma non ci si fida comunque di un percorso.
    return videos_dir() / Path(name).name


def new_video_name(ext: str) -> str:
    return f"{secrets.token_hex(16)}{ext}"


def delete_videos(names) -> None:
    for name in names:
        if not name:
            continue
        try:
            os.remove(video_path(name))
        except FileNotFoundError:
            pass
