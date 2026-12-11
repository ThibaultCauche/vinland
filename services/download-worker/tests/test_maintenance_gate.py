"""Routes de maintenance : reservees aux admins Navidrome. La cle X-Api-Key
etant lisible dans l'APK public, n'importe qui pouvait mettre la
bibliotheque a la corbeille ou faire reecrire tous les tags (audit 12/2026)."""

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


def _call(
    url: str, method: str = "POST", headers=None, body: bytes = b""
) -> tuple[int, dict]:
    req = urllib.request.Request(
        url,
        data=body if method != "GET" else None,
        method=method,
        headers=headers or {},
    )
    try:
        with urllib.request.urlopen(req, timeout=5) as resp:
            return resp.status, json.loads(resp.read() or b"{}")
    except urllib.error.HTTPError as err:
        return err.code, json.loads(err.read() or b"{}")


@pytest.fixture
def no_side_effects(monkeypatch):
    calls = {"deletion": 0, "tags": []}
    monkeypatch.setattr(
        server,
        "_run_deletion_cycle",
        lambda: calls.__setitem__("deletion", calls["deletion"] + 1) or {},
    )
    monkeypatch.setattr(
        server, "_run_tag_scan_job", lambda job_id: calls["tags"].append(job_id)
    )
    monkeypatch.setattr(server.deletion, "_navidrome_creds_configured", lambda: True)
    return calls


def test_un_inconnu_avec_l_ancienne_cle_ne_peut_plus_lancer_la_suppression(
    base_url, navidrome, monkeypatch, no_side_effects
):
    monkeypatch.setenv("DELETION_ENABLED", "true")
    status, _ = _call(
        f"{base_url}/maintenance/run-deletion-check", headers={"X-Api-Key": "test"}
    )
    assert status == 403
    assert no_side_effects["deletion"] == 0


def test_un_ami_sans_droits_admin_ne_peut_pas_lancer_la_suppression(
    base_url, navidrome, monkeypatch, no_side_effects
):
    monkeypatch.setenv("DELETION_ENABLED", "true")
    status, _ = _call(
        f"{base_url}/maintenance/run-deletion-check",
        headers=navidrome.subsonic_headers("bob", "b"),
    )
    assert status == 403
    assert no_side_effects["deletion"] == 0


def test_meme_l_admin_ne_lance_pas_la_suppression_desactivee_sur_le_nas(
    base_url, navidrome, monkeypatch, no_side_effects
):
    monkeypatch.setenv("DELETION_ENABLED", "false")
    status, _ = _call(
        f"{base_url}/maintenance/run-deletion-check",
        headers=navidrome.subsonic_headers("alice", "a"),
    )
    assert status == 403
    assert no_side_effects["deletion"] == 0


def test_l_admin_lance_la_suppression_quand_elle_est_activee(
    base_url, navidrome, monkeypatch, no_side_effects
):
    monkeypatch.setenv("DELETION_ENABLED", "true")
    status, _ = _call(
        f"{base_url}/maintenance/run-deletion-check",
        headers=navidrome.subsonic_headers("alice", "a"),
    )
    assert status == 200
    assert no_side_effects["deletion"] == 1


def test_le_scan_des_tags_est_reserve_a_l_admin(base_url, navidrome, no_side_effects):
    status, _ = _call(
        f"{base_url}/maintenance/run-tag-scan", headers={"X-Api-Key": "test"}
    )
    assert status == 403
    status, _ = _call(
        f"{base_url}/maintenance/run-tag-scan",
        headers=navidrome.subsonic_headers("bob", "b"),
    )
    assert status == 403
    status, body = _call(
        f"{base_url}/maintenance/run-tag-scan",
        headers=navidrome.subsonic_headers("alice", "a"),
    )
    assert status in (200, 202)
    assert body["status"] == "queued"
    assert len(no_side_effects["tags"]) == 1


def test_l_apercu_de_la_corbeille_est_aussi_reserve_a_l_admin(base_url, navidrome):
    status, _ = _call(
        f"{base_url}/maintenance/trash",
        method="GET",
        headers=navidrome.subsonic_headers("bob", "b"),
    )
    assert status == 403
