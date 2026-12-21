"""Boite de reception : chacun ne lit et ne vide que la sienne, et un
partage porte toujours le vrai nom de son auteur."""

from __future__ import annotations

import json
import threading
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer

import pytest
import server


@pytest.fixture
def base_url():
    httpd = ThreadingHTTPServer(("127.0.0.1", 0), server.Handler)
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    yield f"http://127.0.0.1:{httpd.server_address[1]}"
    httpd.shutdown()


def _call(url, method="GET", headers=None, payload=None):
    data = json.dumps(payload).encode() if payload is not None else None
    req = urllib.request.Request(
        url,
        data=data,
        method=method,
        headers={"Content-Type": "application/json", **(headers or {})},
    )
    try:
        with urllib.request.urlopen(req, timeout=5) as resp:
            raw = resp.read()
            return resp.status, json.loads(raw) if raw else None
    except urllib.error.HTTPError as err:
        raw = err.read()
        try:
            return err.code, json.loads(raw)
        except ValueError:
            return err.code, None


def _share(to="bob", sender="alice"):
    return {"to": to, "from": sender, "type": "track", "itemId": "t1", "title": "Titre"}


def test_un_ami_ne_peut_plus_lire_la_boite_d_un_autre(base_url, navidrome):
    status, _ = _call(
        f"{base_url}/shares/bob", headers=navidrome.subsonic_headers("alice", "a")
    )
    assert status == 403


def test_on_lit_sa_propre_boite(base_url, navidrome):
    status, _ = _call(
        f"{base_url}/shares",
        "POST",
        navidrome.subsonic_headers("alice", "a"),
        _share(to="bob"),
    )
    assert status == 201
    status, shares = _call(
        f"{base_url}/shares/bob", headers=navidrome.subsonic_headers("bob", "b")
    )
    assert status == 200
    assert shares[0]["from"] == "alice"


def test_on_ne_peut_pas_envoyer_un_partage_au_nom_de_quelqu_un_d_autre(
    base_url, navidrome
):
    status, share = _call(
        f"{base_url}/shares",
        "POST",
        navidrome.subsonic_headers("bob", "b"),
        _share(to="alice", sender="alice"),
    )
    assert status == 201
    assert share["from"] == "bob"


def test_on_ne_peut_pas_vider_la_boite_d_un_autre(base_url, navidrome):
    status, share = _call(
        f"{base_url}/shares",
        "POST",
        navidrome.subsonic_headers("alice", "a"),
        _share(to="bob"),
    )
    status, _ = _call(
        f"{base_url}/shares/bob/{share['id']}",
        "DELETE",
        navidrome.subsonic_headers("alice", "a"),
    )
    assert status == 403
    status, _ = _call(
        f"{base_url}/shares/bob/{share['id']}",
        "DELETE",
        navidrome.subsonic_headers("bob", "b"),
    )
    assert status == 204


def test_sans_authentification_rien_n_est_lisible(base_url, navidrome):
    assert _call(f"{base_url}/shares/bob")[0] == 401


def test_l_ancienne_cle_marche_pendant_la_transition_puis_plus(
    base_url, navidrome, monkeypatch
):
    monkeypatch.delenv("ACCEPT_LEGACY_API_KEY", raising=False)
    assert _call(f"{base_url}/shares/bob", headers={"X-Api-Key": "test"})[0] == 200
    monkeypatch.setenv("ACCEPT_LEGACY_API_KEY", "false")
    assert _call(f"{base_url}/shares/bob", headers={"X-Api-Key": "test"})[0] == 401


def _feedback():
    return {
        "type": "Bug",
        "title": "Ca plante",
        "description": "@everyone au secours",
        "appVersion": "2.5.0",
        "platform": "android",
    }


def test_un_retour_part_sur_discord_sans_mentions_possibles(
    base_url, navidrome, monkeypatch
):
    sent = []
    monkeypatch.setenv("DISCORD_WEBHOOK_URL", "https://discord.invalid/webhook")
    monkeypatch.setattr(
        server, "_post_to_discord", lambda url, payload: sent.append(payload) or True
    )
    server._feedback_times.clear()
    status, _ = _call(
        f"{base_url}/feedback",
        "POST",
        navidrome.subsonic_headers("bob", "b"),
        _feedback(),
    )
    assert status == 204
    assert sent[0]["allowed_mentions"] == {"parse": []}
    assert "**Par** : bob" in sent[0]["content"]
    assert sent[0]["thread_name"] == "[Bug] Ca plante"


def test_les_retours_sont_limites_pour_eviter_le_spam(base_url, navidrome, monkeypatch):
    monkeypatch.setenv("DISCORD_WEBHOOK_URL", "https://discord.invalid/webhook")
    monkeypatch.setattr(server, "_post_to_discord", lambda url, payload: True)
    server._feedback_times.clear()
    headers = navidrome.subsonic_headers("bob", "b")
    codes = [
        _call(f"{base_url}/feedback", "POST", headers, _feedback())[0] for _ in range(6)
    ]
    assert codes == [204] * 5 + [429]


def test_un_retour_sans_authentification_est_refuse(base_url, navidrome, monkeypatch):
    monkeypatch.setenv("DISCORD_WEBHOOK_URL", "https://discord.invalid/webhook")
    assert _call(f"{base_url}/feedback", "POST", {}, _feedback())[0] == 401
