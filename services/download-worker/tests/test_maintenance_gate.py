"""Routes de maintenance coupees tant que le NAS ne les active pas : la cle
X-Api-Key etant lisible dans l'APK public, n'importe qui pouvait mettre la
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
    thread = threading.Thread(target=httpd.serve_forever, daemon=True)
    thread.start()
    yield f"http://127.0.0.1:{httpd.server_address[1]}"
    httpd.shutdown()


def _post(url: str) -> tuple[int, dict]:
    req = urllib.request.Request(
        url, data=b"", method="POST", headers={"X-Api-Key": "test"}
    )
    try:
        with urllib.request.urlopen(req, timeout=5) as resp:
            return resp.status, json.loads(resp.read() or b"{}")
    except urllib.error.HTTPError as err:
        return err.code, json.loads(err.read() or b"{}")


def test_un_inconnu_avec_la_cle_ne_peut_plus_lancer_la_suppression(
    base_url, monkeypatch
):
    monkeypatch.delenv("DELETION_ENABLED", raising=False)
    called = []
    monkeypatch.setattr(server, "_run_deletion_cycle", lambda: called.append(1))
    status, _ = _post(f"{base_url}/maintenance/run-deletion-check")
    assert status == 403
    assert called == []


def test_suppression_toujours_refusee_si_desactivee_explicitement(
    base_url, monkeypatch
):
    monkeypatch.setenv("DELETION_ENABLED", "false")
    called = []
    monkeypatch.setattr(server, "_run_deletion_cycle", lambda: called.append(1))
    status, _ = _post(f"{base_url}/maintenance/run-deletion-check")
    assert status == 403
    assert called == []


def test_le_scan_des_tags_est_coupe_par_defaut(base_url, monkeypatch):
    monkeypatch.delenv("TAG_SCAN_ENABLED", raising=False)
    started = []
    monkeypatch.setattr(
        server, "_run_tag_scan_job", lambda job_id: started.append(job_id)
    )
    status, _ = _post(f"{base_url}/maintenance/run-tag-scan")
    assert status == 403
    assert started == []


def test_le_scan_des_tags_marche_quand_le_nas_l_active(base_url, monkeypatch):
    monkeypatch.setenv("TAG_SCAN_ENABLED", "true")
    started = []
    monkeypatch.setattr(
        server, "_run_tag_scan_job", lambda job_id: started.append(job_id)
    )
    status, body = _post(f"{base_url}/maintenance/run-tag-scan")
    assert status in (200, 202)
    assert body["status"] == "queued"
