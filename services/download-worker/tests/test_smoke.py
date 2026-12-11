"""Auto-check du chemin Lidarr-avant-spotdl (voir server.py::_try_lidarr et
lidarr.py) -- pas d'acces reseau/NAS reel ici (impossible a tester contre le
Lidarr de l'utilisateur depuis cet environnement), juste la logique de
branchement et le matching d'album, monkeypatches. Lance avec :
    python -m pytest (depuis services/download-worker)
"""

from __future__ import annotations

import os

os.environ.setdefault("DOWNLOAD_WORKER_API_KEY", "test")
os.environ.setdefault("MUSIC_DIR", "./_test-music-smoke")

import beets_tagger
import lidarr
import server


def test_normalize_and_find_album():
    albums = [
        {
            "id": 1,
            "title": "Discovery",
            "statistics": {"trackCount": 14, "trackFileCount": 0},
        },
        {"id": 2, "title": "Random Access Memories (Deluxe)", "statistics": {}},
    ]
    orig = lidarr._request
    lidarr._request = lambda method, path, params=None, json_body=None, timeout=20: (
        albums
    )
    try:
        assert lidarr._find_album(1, "Discovery")["id"] == 1
        assert lidarr._find_album(1, "random access memories")["id"] == 2
        assert lidarr._find_album(1, "Nope Not There") is None
    finally:
        lidarr._request = orig
    print("ok: _normalize / _find_album")


def test_try_lidarr_not_configured_falls_back():
    server._jobs.clear()
    server._jobs["j1"] = {"job_id": "j1", "status": "running", "stage": "queued"}
    orig_configured = lidarr.configured
    lidarr.configured = lambda: False
    try:
        assert server._try_lidarr("j1", "Daft Punk", "Discovery") is False
    finally:
        lidarr.configured = orig_configured
    print("ok: pas configure -> repli spotdl (pas d'exception, pas de 'done')")
    assert server._jobs["j1"]["status"] != "done"


def test_try_lidarr_success_marks_job_done():
    server._jobs.clear()
    server._jobs["j2"] = {"job_id": "j2", "status": "running", "stage": "queued"}
    music_root = server._music_dir_root()
    music_root.mkdir(parents=True, exist_ok=True)
    new_file = music_root / "Daft Punk" / "Discovery" / "One More Time.mp3"

    orig_configured, orig_try_download = lidarr.configured, lidarr.try_download
    orig_trigger_scan = server._trigger_navidrome_scan

    def fake_try_download(artist, album, on_stage, timeout_seconds):
        on_stage("lidarr_searching_artist")
        on_stage("lidarr_downloading")
        new_file.parent.mkdir(parents=True, exist_ok=True)
        new_file.write_bytes(b"fake mp3 bytes")
        return True

    lidarr.configured = lambda: True
    lidarr.try_download = fake_try_download
    server._trigger_navidrome_scan = lambda: (False, "scan saute (test)")
    try:
        result = server._try_lidarr("j2", "Daft Punk", "Discovery")
        assert result is True, "devrait signaler un succes a _run_job"
        job = server._jobs["j2"]
        assert job["status"] == "done"
        assert job["source"] == "lidarr"
        assert job["stage"] == "done"
        assert str(new_file) in job["files"]
    finally:
        lidarr.configured, lidarr.try_download = orig_configured, orig_try_download
        server._trigger_navidrome_scan = orig_trigger_scan
        new_file.unlink()
    print("ok: succes Lidarr -> job 'done' avec source=lidarr et le bon fichier")


def test_try_lidarr_success_but_no_new_file_falls_back():
    server._jobs.clear()
    server._jobs["j3"] = {"job_id": "j3", "status": "running", "stage": "queued"}
    orig_configured, orig_try_download = lidarr.configured, lidarr.try_download
    lidarr.configured = lambda: True
    lidarr.try_download = lambda artist, album, on_stage, timeout_seconds: True
    try:
        result = server._try_lidarr("j3", "Daft Punk", "Discovery")
        assert result is False, (
            "Lidarr dit 'ok' mais rien sur le disque -> repli, pas 'done'"
        )
        assert server._jobs["j3"]["status"] != "done"
    finally:
        lidarr.configured, lidarr.try_download = orig_configured, orig_try_download
    print("ok: succes Lidarr sans fichier detecte -> repli prudent sur spotdl")


def test_no_album_skips_lidarr_entirely():
    server._jobs.clear()
    server._jobs["j4"] = {"job_id": "j4", "status": "running", "stage": "queued"}
    called = []
    orig_configured = lidarr.configured
    lidarr.configured = lambda: called.append(True) or True
    try:
        assert server._try_lidarr("j4", "Daft Punk", None) is False
        assert not called, "Lidarr ne doit meme pas etre consulte sans nom d'album"
    finally:
        lidarr.configured = orig_configured
    print("ok: pas d'album connu -> Lidarr saute sans etre appele")


def test_finish_job_success_calls_beets_before_scan():
    server._jobs.clear()
    server._jobs["j5"] = {"job_id": "j5", "status": "running", "stage": "queued"}
    call_order = []
    orig_retag, orig_scan, orig_wait = (
        beets_tagger.retag_paths,
        server._trigger_navidrome_scan,
        server._wait_for_scan_to_finish,
    )
    beets_tagger.retag_paths = lambda files, root, state: (
        call_order.append("beets") or {"ok": True}
    )
    server._trigger_navidrome_scan = lambda: (
        call_order.append("scan") or (False, "saute (test)")
    )
    server._wait_for_scan_to_finish = lambda: None
    try:
        server._finish_job_success("j5", ["/music/x.mp3"], source="spotdl")
        assert call_order == ["beets", "scan"], (
            "beets doit tourner AVANT le scan Navidrome"
        )
        assert server._jobs["j5"]["status"] == "done"
    finally:
        beets_tagger.retag_paths = orig_retag
        server._trigger_navidrome_scan = orig_scan
        server._wait_for_scan_to_finish = orig_wait
    print("ok: _finish_job_success retague avant de declencher le scan Navidrome")


def test_tag_scan_job_reaches_done():
    server._tag_jobs.clear()
    server._tag_jobs["t1"] = {
        "job_id": "t1",
        "status": "queued",
        "stage": "queued",
        "summary": None,
        "error": None,
        "created_at": 0,
    }
    orig = beets_tagger.retag_library
    beets_tagger.retag_library = lambda root, state: {
        "ok": True,
        "summary": "3 retagues",
    }
    try:
        server._run_tag_scan_job("t1")
        job = server._tag_jobs["t1"]
        assert job["status"] == "done"
        assert job["stage"] == "done"
        assert job["summary"] == "3 retagues"
    finally:
        beets_tagger.retag_library = orig
    print("ok: job de scan global -> 'done' avec le resume beets")


def test_url_job_uses_ytdlp_and_app_tags():
    import subprocess
    import threading
    from pathlib import Path

    assert server._valid_media_url("https://youtu.be/abc")
    assert server._valid_media_url("https://soundcloud.com/a/b")
    assert server._valid_media_url("https://music.youtube.com/watch?v=x")
    assert server._valid_media_url("https://evil.com/youtube.com") is None
    assert server._valid_media_url("file:///etc/passwd") is None
    assert server._valid_media_url("https://youtube.com.evil.com/x") is None

    server._download_semaphore = threading.Semaphore(1)
    server._jobs.clear()
    server._jobs["j6"] = {"job_id": "j6", "status": "queued", "stage": "queued"}
    seen = {}

    def fake_ytdlp(url, template):
        seen["url"] = url
        path = Path(template.replace("%(ext)s", "mp3"))
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(b"")
        return subprocess.CompletedProcess([], 0, "", "")

    orig = (
        server._run_ytdlp,
        server._try_lidarr,
        server._write_tags,
        server._finish_job_success,
    )
    server._run_ytdlp = fake_ytdlp
    server._try_lidarr = lambda *a: (_ for _ in ()).throw(
        AssertionError("Lidarr appele")
    )
    server._write_tags = lambda files, artist, title, album: seen.update(
        tags=(files, artist, title)
    )
    server._finish_job_success = lambda job_id, files, source: seen.update(
        source=source
    )
    try:
        server._run_job("j6", "Vink", "Trop tard", None, "https://youtu.be/abc")
        assert seen["url"] == "https://youtu.be/abc"
        files, artist, title = seen["tags"]
        assert files and files[0].endswith(
            os.path.join("Vink", "Trop tard", "Trop tard.mp3")
        )
        assert (artist, title) == ("Vink", "Trop tard")
        assert seen["source"] == "yt-dlp"
        assert server._jobs["j6"]["stage"] == "downloading"
    finally:
        (
            server._run_ytdlp,
            server._try_lidarr,
            server._write_tags,
            server._finish_job_success,
        ) = orig
    print("ok: lien YouTube -> yt-dlp, sans Lidarr, tags de l'app")


if __name__ == "__main__":
    test_url_job_uses_ytdlp_and_app_tags()
    test_normalize_and_find_album()
    test_try_lidarr_not_configured_falls_back()
    test_try_lidarr_success_marks_job_done()
    test_try_lidarr_success_but_no_new_file_falls_back()
    test_no_album_skips_lidarr_entirely()
    test_finish_job_success_calls_beets_before_scan()
    test_tag_scan_job_reaches_done()
    import shutil

    shutil.rmtree(os.environ["MUSIC_DIR"], ignore_errors=True)
    print("\nAll smoke checks passed.")
