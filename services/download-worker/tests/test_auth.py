"""Telechargements : authentifies par le compte Navidrome, ancienne cle
acceptee seulement pendant la transition."""

from __future__ import annotations

import json
import threading
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer

import pytest
import server


@pytest.fixture
def base_url(monkeypatch):
    # Aucun vrai telechargement : le job reste "queued".
    monkeypatch.setattr(server, "_run_job", lambda *args, **kwargs: None)
    server._jobs.clear()
    server._job_owner.clear()
    httpd = ThreadingHTTPServer(("127.0.0.1", 0), server.Handler)
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    yield f"http://127.0.0.1:{httpd.server_address[1]}"
    httpd.shutdown()


def _download(base_url: str, headers: dict) -> int:
    body = json.dumps({"artist": "Daft Punk", "title": "One More Time"}).encode()
    req = urllib.request.Request(
        f"{base_url}/downloads",
        data=body,
        method="POST",
        headers={"Content-Type": "application/json", **headers},
    )
    try:
        with urllib.request.urlopen(req, timeout=5) as resp:
            return resp.status
    except urllib.error.HTTPError as err:
        return err.code


def test_un_compte_navidrome_valide_peut_telecharger(base_url, navidrome):
    assert _download(base_url, navidrome.subsonic_headers("bob", "b")) == 202


def test_un_mauvais_mot_de_passe_est_refuse(base_url, navidrome):
    assert _download(base_url, navidrome.subsonic_headers("bob", "faux")) == 401


def test_la_cle_d_api_opensubsonic_est_acceptee(base_url, navidrome):
    assert _download(base_url, {"X-Subsonic-ApiKey": "cle-alice"}) == 202


def test_sans_rien_c_est_refuse(base_url, navidrome):
    assert _download(base_url, {}) == 401


def test_l_ancienne_cle_marche_pendant_la_transition_puis_plus(
    base_url, navidrome, monkeypatch
):
    monkeypatch.delenv("ACCEPT_LEGACY_API_KEY", raising=False)
    assert _download(base_url, {"X-Api-Key": "test"}) == 202
    monkeypatch.setenv("ACCEPT_LEGACY_API_KEY", "false")
    assert _download(base_url, {"X-Api-Key": "test"}) == 401


def test_navidrome_n_est_interroge_qu_une_fois_pour_plusieurs_requetes(
    base_url, navidrome
):
    navidrome._Handler.calls = 0
    for _ in range(3):
        assert _download(base_url, navidrome.subsonic_headers("bob", "b")) == 202
    assert navidrome._Handler.calls == 1


def test_un_compte_ne_peut_pas_remplir_la_file_a_l_infini(
    base_url, navidrome, monkeypatch
):
    monkeypatch.setenv("MAX_ACTIVE_JOBS_PER_USER", "2")
    headers = navidrome.subsonic_headers("bob", "b")
    assert _download(base_url, headers) == 202
    assert _download(base_url, headers) == 202
    assert _download(base_url, headers) == 429
    # Les autres comptes ne sont pas bloques.
    assert _download(base_url, navidrome.subsonic_headers("alice", "a")) == 202
