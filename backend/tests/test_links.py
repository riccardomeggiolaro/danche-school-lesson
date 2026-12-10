from app.video_links import classify


def test_youtube():
    for url in (
        "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=10",
        "https://youtu.be/dQw4w9WgXcQ?si=abc",
        "https://m.youtube.com/watch?v=dQw4w9WgXcQ",
        "https://www.youtube.com/shorts/dQw4w9WgXcQ",
        "https://www.youtube.com/live/dQw4w9WgXcQ",
        "https://www.youtube.com/embed/dQw4w9WgXcQ",
    ):
        link = classify(url)
        assert (link.kind, link.video_id) == ("youtube", "dQw4w9WgXcQ"), url
        assert link.url == "https://www.youtube-nocookie.com/embed/dQw4w9WgXcQ"


def test_vimeo():
    assert classify("https://vimeo.com/76979871").url == "https://player.vimeo.com/video/76979871"
    assert classify("https://vimeo.com/76979871/8272103f6e").url == (
        "https://player.vimeo.com/video/76979871?h=8272103f6e"
    )
    assert classify("https://player.vimeo.com/video/76979871?h=abc").url.endswith("?h=abc")


def test_drive():
    for url in (
        "https://drive.google.com/file/d/1AbCdEfGhIjKlMnOp/view?usp=sharing",
        "https://drive.google.com/open?id=1AbCdEfGhIjKlMnOp",
        "https://drive.google.com/uc?id=1AbCdEfGhIjKlMnOp&export=download",
    ):
        link = classify(url)
        assert link.kind == "drive", url
        assert link.url == "https://drive.google.com/file/d/1AbCdEfGhIjKlMnOp/preview"


def test_direct_and_other():
    assert classify("https://cdn.x.it/a/lezione.MP4?sig=1").kind == "mp4"
    assert classify("https://cdn.x.it/a/lezione.webm").kind == "mp4"
    assert classify("https://cdn.x.it/hls/master.m3u8").kind == "hls"
    assert classify("https://www.dropbox.com/s/abc/lezione.mp4?dl=0").kind == "mp4"
    other = classify("https://1drv.ms/v/s!AbC")
    assert (other.kind, other.url) == ("web", "https://1drv.ms/v/s!AbC")
    assert classify("https://www.youtube.com/@canale").kind == "web"
