"""Photos de profil : chacun ne change que la sienne, la lecture reste
publique."""

from __future__ import annotations

import threading
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer

import pytest
import server

PNG = b"\x89PNG\r\n\x1a\n" + b"0" * 32


@pytest.fixture
def base_url():
    httpd = ThreadingHTTPServer(("127.0.0.1", 0), server.Handler)
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    yield f"http://127.0.0.1:{httpd.server_address[1]}"
    httpd.shutdown()


def _put(url, headers):
    req = urllib.request.Request(
        url, data=PNG, method="PUT", headers={"Content-Type": "image/png", **headers}
    )
    try:
        with urllib.request.urlopen(req, timeout=5) as resp:
            return resp.status
    except urllib.error.HTTPError as err:
        return err.code


def test_on_change_sa_propre_photo_et_tout_le_monde_la_voit(base_url, navidrome):
    assert (
        _put(f"{base_url}/avatars/bob", navidrome.subsonic_headers("bob", "b")) == 204
    )
    with urllib.request.urlopen(f"{base_url}/avatars/bob", timeout=5) as resp:
        assert resp.read() == PNG


def test_on_ne_peut_plus_remplacer_la_photo_d_un_autre(base_url, navidrome):
    assert (
        _put(f"{base_url}/avatars/alice", navidrome.subsonic_headers("bob", "b")) == 403
    )


def test_sans_authentification_on_ne_change_rien(base_url, navidrome):
    assert _put(f"{base_url}/avatars/bob", {}) == 401


def test_l_ancienne_cle_marche_pendant_la_transition_puis_plus(
    base_url, navidrome, monkeypatch
):
    monkeypatch.delenv("ACCEPT_LEGACY_API_KEY", raising=False)
    assert _put(f"{base_url}/avatars/bob", {"X-Api-Key": "test"}) == 204
    monkeypatch.setenv("ACCEPT_LEGACY_API_KEY", "false")
    assert _put(f"{base_url}/avatars/bob", {"X-Api-Key": "test"}) == 401
