"""Riconosce il tipo di link video e prepara l'indirizzo per il player dell'app."""

import re
from dataclasses import dataclass
from urllib.parse import parse_qs, urlparse

DIRECT_EXTENSIONS = {".mp4": "mp4", ".m4v": "mp4", ".mov": "mp4", ".webm": "mp4", ".m3u8": "hls"}
_ID = re.compile(r"^[A-Za-z0-9_-]{6,}$")


@dataclass
class VideoLink:
    kind: str  # mp4 | hls | youtube | vimeo | drive | web
    url: str  # cosa deve aprire il player
    video_id: str | None = None


def _host(netloc: str) -> str:
    host = netloc.lower().split("@")[-1].split(":")[0]
    return host[4:] if host.startswith("www.") else host


def _youtube(u) -> str | None:
    host = _host(u.netloc)
    parts = [p for p in u.path.split("/") if p]
    if host == "youtu.be" and parts:
        return parts[0]
    if host in {"youtube.com", "m.youtube.com", "music.youtube.com", "youtube-nocookie.com"}:
        if u.path == "/watch":
            return (parse_qs(u.query).get("v") or [None])[0]
        if len(parts) >= 2 and parts[0] in {"embed", "shorts", "live", "v"}:
            return parts[1]
    return None


def _vimeo(u) -> tuple[str, str | None] | None:
    host = _host(u.netloc)
    parts = [p for p in u.path.split("/") if p]
    if host == "player.vimeo.com" and len(parts) >= 2 and parts[0] == "video":
        return parts[1], (parse_qs(u.query).get("h") or [None])[0]
    if host == "vimeo.com" and parts:
        # vimeo.com/123456, vimeo.com/123456/hash (non in elenco), vimeo.com/canale/x/123456
        numeric = [i for i, p in enumerate(parts) if p.isdigit()]
        if numeric:
            i = numeric[-1]
            private_hash = parts[i + 1] if i + 1 < len(parts) and _ID.match(parts[i + 1]) else None
            return parts[i], private_hash
    return None


def _drive(u) -> str | None:
    if _host(u.netloc) not in {"drive.google.com", "docs.google.com"}:
        return None
    parts = [p for p in u.path.split("/") if p]
    if "d" in parts and parts.index("d") + 1 < len(parts):
        return parts[parts.index("d") + 1]
    return (parse_qs(u.query).get("id") or [None])[0]


def classify(url: str) -> VideoLink:
    u = urlparse(url.strip())
    path = u.path.lower()
    for ext, kind in DIRECT_EXTENSIONS.items():
        if path.endswith(ext):
            return VideoLink(kind, url)

    yt = _youtube(u)
    if yt and _ID.match(yt):
        return VideoLink("youtube", f"https://www.youtube-nocookie.com/embed/{yt}", yt)

    vm = _vimeo(u)
    if vm:
        vid, h = vm
        embed = f"https://player.vimeo.com/video/{vid}" + (f"?h={h}" if h else "")
        return VideoLink("vimeo", embed, vid)

    drive = _drive(u)
    if drive and _ID.match(drive):
        return VideoLink("drive", f"https://drive.google.com/file/d/{drive}/preview", drive)

    return VideoLink("web", url)
